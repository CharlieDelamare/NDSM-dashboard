import Foundation

struct Boat: Equatable, Identifiable {
    var line: String, destination: String, from: String?, expected: Date, planned: Date, isLive: Bool, isCancelled: Bool
    var id: String { "\(line)|\(destination)|\(planned.timeIntervalSince1970)" }
    var delay: Int { Int((expected.timeIntervalSince(planned) / 60).rounded()) }
    var place: String { from.map { "from " + $0 } ?? destination }

    init?(_ j: JSON) {
        guard let e = Fmt.date(j["expected"].string) else { return nil }
        line = j["line"].text ?? ""
        destination = j["destination"].text ?? ""
        from = j["from"].text
        expected = e
        planned = Fmt.date(j["planned"].string) ?? e
        isLive = j["realtime"].bool == true
        isCancelled = j["cancelled"].bool == true
    }
}

struct Ferries: Equatable {
    struct Alert: Equatable, Hashable { var text: String, isWarning: Bool, source: String? }
    /// One card: a line and where it goes.
    struct Line: Identifiable, Equatable {
        var line: String, destination: String, place: String, boats: [Boat]
        var id: String { line + "|" + place }
        func upcoming(_ now: Date) -> [Boat] { boats.filter { !$0.isCancelled && $0.expected > now.addingTimeInterval(-30) } }
    }
    var boats: [Boat], alerts: [Alert], updated: Date?

    init(_ j: JSON) {
        boats = j["departures"].list.compactMap(Boat.init)
        alerts = j["alerts"].list.map { Alert(text: $0["text"].text ?? "", isWarning: $0["level"].string == "warn", source: $0["source"].text) }
        updated = Fmt.date(j["updated"].string)
    }

    /// Centraal always above Pontsteiger, then the order in config.json.
    func lines(order: [String] = [], now: Date = Date()) -> [Line] {
        var out: [Line] = []
        for b in boats where b.expected > now.addingTimeInterval(-30) {
            if let i = out.firstIndex(where: { $0.line == b.line && $0.destination == b.destination }) { out[i].boats.append(b) }
            else { out.append(Line(line: b.line, destination: b.destination, place: b.place, boats: [b])) }
        }
        func rank(_ l: Line) -> Int {
            let p = l.place.lowercased()
            return p.contains("centraal") ? 0 : p.contains("pontsteiger") ? 1 : 2 + (order.firstIndex(of: l.line) ?? 90)
        }
        return out.sorted { (rank($0), $0.boats[0].expected) < (rank($1), $1.boats[0].expected) }
    }

    /// A ferry night runs until 04:00.
    static func nightEnd(_ now: Date) -> Date {
        let cal = Fmt.calendar, four = cal.date(bySettingHour: 4, minute: 0, second: 0, of: now)!
        return now < four ? four : cal.date(byAdding: .day, value: 1, to: four)!
    }
    func tonight(_ line: String, _ destination: String, now: Date = Date()) -> [Boat] {
        let end = Self.nightEnd(now)
        return boats.filter { $0.line == line && $0.destination == destination && $0.expected > now.addingTimeInterval(-30) && $0.planned < end }
    }
    /// The last boat, but only once the timetable clearly reaches past it: GVB publishes a few hours ahead.
    func lastBoat(_ line: String, _ destination: String, now: Date = Date()) -> Boat? {
        guard let last = tonight(line, destination, now: now).last(where: { !$0.isCancelled }) else { return nil }
        let horizon = boats.map(\.expected).max() ?? last.expected
        let tomorrow = boats.contains { $0.line == line && $0.destination == destination && $0.planned >= Self.nightEnd(now) }
        return horizon.timeIntervalSince(last.expected) >= 45 * 60 || tomorrow ? last : nil
    }
}

struct Weather: Equatable {
    struct Hour: Equatable, Identifiable { var time: Date, temp: Double, rain: Int?, code: Int, isDay: Bool; var id: Date { time } }
    struct Day: Equatable, Identifiable {
        var date: Date, code: Int, min: Double, max: Double, chance: Int, rain: Double, wind: Double, windFrom: Double
        var id: Date { date }
    }
    struct Rain: Equatable, Identifiable { var time: Date, mm: Double; var id: Date { time } }

    var temp: Double?, feels: Double?, code: Int, isDay: Bool, wind: Double, windFrom: Double
    var min: Double?, max: Double?, sunrise: Date?, sunset: Date?
    var hours: [Hour], days: [Day], rain: [Rain], rainStep: TimeInterval

    init(_ j: JSON) {
        let c = j["current"], t = j["today"]
        temp = c["temperature_2m"].number; feels = c["apparent_temperature"].number
        code = Int(c["weather_code"].number ?? -1); isDay = c["is_day"].number != 0
        wind = c["wind_speed_10m"].number ?? 0; windFrom = c["wind_direction_10m"].number ?? 0
        min = t["min"].number; max = t["max"].number
        sunrise = Fmt.date(t["sunrise"].string); sunset = Fmt.date(t["sunset"].string)
        hours = j["hourly"].list.compactMap { h in
            guard let at = Fmt.date(h["time"].string) else { return nil }
            return Hour(time: at, temp: h["temp"].number ?? 0, rain: h["pop"].number.map { Int($0) }, code: Int(h["code"].number ?? -1), isDay: h["isDay"].number != 0)
        }
        days = j["days"].list.compactMap { d in
            guard let at = d["date"].string.flatMap(Fmt.day(from:)) else { return nil }
            return Day(date: at, code: Int(d["code"].number ?? -1), min: d["min"].number ?? 0, max: d["max"].number ?? 0,
                       chance: Int(d["pop"].number ?? 0), rain: d["rain"].number ?? 0, wind: d["wind"].number ?? 0, windFrom: d["windDir"].number ?? 0)
        }
        rain = j["rain"]["points"].list.compactMap { p in Fmt.date(p["time"].string).map { Rain(time: $0, mm: p["mmh"].number ?? 0) } }
        rainStep = (j["rain"]["stepMinutes"].number ?? 5) * 60
    }

    func nextHours(_ now: Date, _ n: Int) -> [Hour] { Array(hours.filter { $0.time > now }.prefix(n)) }

    struct RainSummary: Equatable { var text: String, isWet: Bool, starts: Date?, kind: String }
    func rainSummary(_ now: Date = Date()) -> RainSummary {
        let wet = 0.1, pts = rain.filter { $0.time > now.addingTimeInterval(-300) }
        guard let first = pts.first else { return RainSummary(text: "Rain forecast out of date", isWet: false, starts: nil, kind: "Rain") }
        let peak = pts.map(\.mm).max() ?? 0, kind = peak < 1 ? "Light rain" : peak < 4 ? "Rain" : "Heavy rain"
        guard let start = pts.first(where: { $0.mm >= wet }) else { return RainSummary(text: "Dry for the next 2 hours", isWet: false, starts: nil, kind: kind) }
        func mins(_ d: Date) -> Int { Swift.max(0, Fmt.minutes(until: d, from: now)) }
        if first.mm >= wet {
            guard let dry = pts.first(where: { $0.mm < wet }) else { return RainSummary(text: "Raining for the next 2 hours", isWet: true, starts: nil, kind: kind) }
            return RainSummary(text: "Raining now · dry in ~\(mins(dry.time)) min (\(Fmt.time(dry.time)))", isWet: true, starts: nil, kind: kind)
        }
        return RainSummary(text: "\(kind) in ~\(mins(start.time)) min (\(Fmt.time(start.time)))", isWet: true, starts: start.time, kind: kind)
    }
    /// Bar height, 0 to 1; roughly logarithmic, so drizzle still shows.
    static func barHeight(_ mm: Double) -> Double { mm <= 0 ? 0 : Swift.min(1, log10(1 + mm * 3) / log10(31)) }

    /// WMO weather codes
    static func sky(_ code: Int, isDay: Bool = true) -> (text: String, symbol: String) {
        switch code {
        case 0: return ("Clear", isDay ? "sun.max" : "moon")
        case 1: return ("Mostly clear", isDay ? "cloud.sun" : "cloud.moon")
        case 2: return ("Partly cloudy", isDay ? "cloud.sun" : "cloud.moon")
        case 3: return ("Overcast", "cloud")
        case 45: return ("Fog", "cloud.fog")
        case 48: return ("Freezing fog", "cloud.fog")
        case 51: return ("Light drizzle", "cloud.drizzle")
        case 53: return ("Drizzle", "cloud.drizzle")
        case 55: return ("Heavy drizzle", "cloud.drizzle")
        case 56, 57: return ("Freezing drizzle", "cloud.sleet")
        case 61: return ("Light rain", "cloud.rain")
        case 63: return ("Rain", "cloud.rain")
        case 65: return ("Heavy rain", "cloud.heavyrain")
        case 66, 67: return ("Freezing rain", "cloud.sleet")
        case 71: return ("Light snow", "cloud.snow")
        case 73: return ("Snow", "cloud.snow")
        case 75: return ("Heavy snow", "snowflake")
        case 77: return ("Snow grains", "cloud.snow")
        case 80, 81: return ("Showers", "cloud.rain")
        case 82: return ("Violent showers", "cloud.bolt.rain")
        case 85, 86: return ("Snow showers", "cloud.snow")
        case 95: return ("Thunderstorm", "cloud.bolt.rain")
        case 96, 99: return ("Thunderstorm, hail", "cloud.bolt.rain")
        default: return ("—", "cloud")
        }
    }
}
