import Foundation

/// Times are always Amsterdam's, wherever the phone is: it's the boat's clock that counts.
enum Fmt {
    static let zone = TimeZone(identifier: "Europe/Amsterdam")!
    static let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601) // weeks start on Monday
        c.timeZone = zone
        return c
    }()

    private static func formatter(_ format: String, _ locale: String = "en_GB") -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: locale)
        f.timeZone = zone
        f.dateFormat = format
        return f
    }
    private static let hhmm = formatter("HH:mm"), hh = formatter("HH"), long = formatter("EEEE d MMMM")
    private static let short = formatter("EEE d"), ymd = formatter("yyyy-MM-dd", "en_US_POSIX"), monthYear = formatter("MMMM yyyy")
    private static let weekday = formatter("EEEE"), dayMonth = formatter("d MMMM"), brief = formatter("EEE d MMM"), shortDate = formatter("d MMM")

    static func time(_ d: Date) -> String { hhmm.string(from: d) }
    static func hour(_ d: Date) -> String { hh.string(from: d) }
    static func longDay(_ d: Date) -> String { long.string(from: d) }
    static func shortDay(_ d: Date) -> String { short.string(from: d) }
    static func month(_ d: Date) -> String { monthYear.string(from: d) }
    static func weekday(_ d: Date) -> String { weekday.string(from: d) }
    static func dayMonth(_ d: Date) -> String { dayMonth.string(from: d) }
    static func brief(_ d: Date) -> String { brief.string(from: d) }
    static func shortDate(_ d: Date) -> String { shortDate.string(from: d) }
    static func day(_ d: Date) -> String { ymd.string(from: d) }
    static func day(from s: String) -> Date? { ymd.date(from: s) }

    private static let iso = ISO8601DateFormatter()
    /// "2026-12-28T22:29:46.130Z" from the dashboard, "…46.130123+00:00" from Home Assistant.
    static func date(_ s: String?) -> Date? {
        guard var s, s.count >= 19, s.contains("T") else { return nil }
        var fraction = 0.0
        if let r = s.range(of: #"\.\d+"#, options: .regularExpression) {
            fraction = Double("0" + s[r]) ?? 0
            s.removeSubrange(r)
        }
        return iso.date(from: s)?.addingTimeInterval(fraction)
    }

    static func minutes(until d: Date, from now: Date = Date()) -> Int { Int((d.timeIntervalSince(now) / 60).rounded()) }
    static func minutesLeft(until end: Date, from now: Date = Date()) -> String {
        let m = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        return (m < 60 ? "\(m) min" : "\(m / 60) h \(String(format: "%02d", m % 60)) min") + " left"
    }
    /// 336 -> "5:36"
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds)), h = s / 3600
        return h > 0 ? String(format: "%d:%02d:%02d", h, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    static func degrees(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "–" }
    static func sentence(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "_", with: " ")
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}
