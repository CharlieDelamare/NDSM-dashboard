import SwiftUI

/// The iPhone's Now screen: weather, ferries and the week.
struct NowView: View {
    @Environment(Store.self) private var store
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                WeatherPanel()
                FerryPanel()
                Panel { VStack(alignment: .leading, spacing: 8) { Text("Next 7 days").font(.serif(20)); WeekList() }.padding(16) }
            }
            .padding(16)
        }
        .refreshable { await store.reload() }
    }
}

struct ClockPanel: View {
    var body: some View {
        TimelineView(.everyMinute) { t in
            VStack(alignment: .leading, spacing: 4) {
                Text(Fmt.time(t.date)).font(.serif(84, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                Text(Fmt.longDay(t.date)).font(.serif(21, .regular)).foregroundStyle(C.muted)
            }
            .padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(C.panel, in: RoundedRectangle(cornerRadius: 24)).overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(C.edge) }
    }
}

struct WeatherPanel: View {
    var fills = false
    @Environment(Store.self) private var store

    var body: some View {
        TimelineView(.everyMinute) { t in
            VStack(alignment: .leading, spacing: 12) {
                if let w = store.weather { content(w, t.date) } else { Text("Weather is loading").foregroundStyle(C.muted).frame(maxWidth: .infinity, minHeight: 120) }
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        }
        .background(C.panel, in: RoundedRectangle(cornerRadius: 24)).overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(C.edge) }
        .contentShape(Rectangle())
        .onTapGesture { if store.isWide { store.sheet = .week } } // the phone shows the week further down
    }

    @ViewBuilder private func content(_ w: Weather, _ now: Date) -> some View {
        let sky = Weather.sky(w.code, isDay: w.isDay), rain = w.rainSummary(now)
        HStack(spacing: 16) {
            Image(systemName: sky.symbol).font(.system(size: 42)).foregroundStyle(C.emerald).frame(width: 60)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Fmt.degrees(w.temp)).font(.serif(42))
                    Text("\(sky.text), feels \(Fmt.degrees(w.feels))").foregroundStyle(C.muted).lineLimit(2).minimumScaleFactor(0.8)
                }
                HStack(spacing: 5) {
                    WindArrow(from: w.windFrom)
                    Text("\(Int(w.wind.rounded()))").bold()
                    Text("km/h · today").foregroundStyle(C.muted)
                    Text("\(w.min.map { "\(Int($0.rounded()))" } ?? "–")–\(Fmt.degrees(w.max))").bold()
                }
                HStack(spacing: 14) {
                    if let s = w.sunrise { Label { Text(Fmt.time(s)).bold() } icon: { Image(systemName: "sunrise").foregroundStyle(C.ochre) } }
                    if let s = w.sunset { Label { Text(Fmt.time(s)).bold() } icon: { Image(systemName: "sunset").foregroundStyle(C.ochre) } }
                }
            }
            .font(.subheadline)
        }
        Text(rain.text).font(.headline).foregroundStyle(rain.isWet ? C.blue : C.muted)
        RainBars(rain: w.rain, step: w.rainStep, now: now).frame(minHeight: 54, maxHeight: fills ? .infinity : 54).padding(.horizontal, 4).background(C.tile, in: RoundedRectangle(cornerRadius: 12))
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(w.nextHours(now, 12)) { h in
                    VStack(spacing: 5) {
                        Text(Fmt.hour(h.time) + "h").foregroundStyle(C.muted)
                        Image(systemName: Weather.sky(h.code, isDay: h.isDay).symbol).font(.system(size: 18)).foregroundStyle(C.emerald).frame(height: 22)
                        Text(Fmt.degrees(h.temp)).font(.subheadline.weight(.semibold))
                        Text(h.rain.map { "\($0)%" } ?? "–").foregroundStyle((h.rain ?? 0) >= 20 ? C.blue : C.muted.opacity(0.6))
                    }
                    .font(.caption).frame(width: 52).padding(.vertical, 9).background(C.tile, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }
}

/// Points the way the wind blows: a south-westerly points north-east.
struct WindArrow: View {
    var from: Double
    var body: some View {
        Image(systemName: "arrow.up").font(.caption.weight(.bold)).foregroundStyle(C.emerald).rotationEffect(.degrees(from + 180))
            .accessibilityLabel("Wind from \(["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][Int((from / 45).rounded()) % 8])")
    }
}

struct WeekList: View {
    @Environment(Store.self) private var store
    var body: some View {
        let days = store.weather?.days ?? [], low = days.map(\.min).min() ?? 0, high = days.map(\.max).max() ?? 1, span = max(1, high - low)
        VStack(spacing: 0) {
            ForEach(days) { d in
                let sky = Weather.sky(d.code)
                HStack(spacing: 10) {
                    Text(d.id == days.first?.id ? "Today" : Fmt.shortDay(d.date)).fontWeight(.semibold).frame(width: 58, alignment: .leading)
                    Image(systemName: sky.symbol).font(.system(size: 20)).foregroundStyle(C.emerald).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sky.text).lineLimit(1).minimumScaleFactor(0.8)
                        HStack(spacing: 4) {
                            if d.chance >= 10 { Text("\(d.chance)%" + (d.rain >= 0.1 ? " · \(String(format: "%.1f", d.rain)) mm" : "")).foregroundStyle(C.blue) }
                            WindArrow(from: d.windFrom)
                            Text("\(Int(d.wind.rounded()))").foregroundStyle(C.muted)
                        }
                        .font(.caption).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(Fmt.degrees(d.min)).foregroundStyle(C.muted).frame(width: 32, alignment: .trailing)
                    Capsule().fill(C.tile).frame(width: 50, height: 5).overlay(alignment: .leading) {
                        Capsule().fill(LinearGradient(colors: [C.blue, C.ochre], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, (d.max - d.min) / span * 50)).offset(x: (d.min - low) / span * 50)
                    }
                    Text(Fmt.degrees(d.max)).fontWeight(.semibold).frame(width: 32, alignment: .trailing)
                }
                .font(.subheadline).padding(.vertical, 10)
                if d.id != days.last?.id { Divider().overlay(C.edge) }
            }
        }
    }
}

struct FerryPanel: View {
    var fills = false
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        let shown = store.towardsHome ? store.ferriesHome : store.ferries
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ferries").font(.serif(20))
                if let u = shown?.updated { Text("updated \(Fmt.time(u))").font(.footnote).foregroundStyle(C.muted) }
                Spacer()
            }
            Picker("Direction", selection: $store.towardsHome) {
                Text("From NDSM").tag(false)
                Text("To NDSM").tag(true)
            }
            .pickerStyle(.segmented)
            ForEach(shown?.alerts ?? [], id: \.self) { a in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: a.isWarning ? "exclamationmark.triangle" : "info.circle")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.text).fixedSize(horizontal: false, vertical: true)
                        if let s = a.source { Text("\(s) service message").opacity(0.7) }
                    }
                }
                .font(.footnote).foregroundStyle(a.isWarning ? C.ochre : C.blue).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background((a.isWarning ? C.ochre : C.blue).opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }
            TimelineView(.periodic(from: .now, by: 10)) { t in
                let lines = shown?.lines(order: store.config["ferry"]["lines"].strings, now: t.date) ?? []
                VStack(spacing: 8) {
                    if lines.isEmpty { Text(shown == nil ? "Loading…" : "No departures in the feed right now").foregroundStyle(C.muted).frame(maxWidth: .infinity, minHeight: 60) }
                    ForEach(lines) { card($0, t.date) }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .top)
        .background(C.panel, in: RoundedRectangle(cornerRadius: 24)).overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(C.edge) }
    }

    private func card(_ l: Ferries.Line, _ now: Date) -> some View {
        let boats = l.upcoming(now), next = boats.first, m = next.map { Fmt.minutes(until: $0.expected, from: now) }
        return Button { store.sheet = .ferry(line: l.line, destination: l.destination) } label: {
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    LineBadge(line: l.line)
                    Text(l.place).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    if let m {
                        Text(m <= 0 ? "now" : "\(m)").font(.system(size: 30, weight: .bold)).monospacedDigit()
                        if m > 0 { Text("min").font(.footnote.weight(.semibold)).foregroundStyle(C.muted) }
                    } else { Text("Cancelled").foregroundStyle(C.red) }
                }
                HStack(spacing: 6) {
                    if let b = next {
                        Text(Fmt.time(b.expected))
                        if b.delay >= 1 { Text("+\(b.delay)").fontWeight(.semibold).foregroundStyle(C.ochre) }
                        if b.isLive { Circle().fill(C.emerald).frame(width: 7, height: 7).accessibilityLabel("Live") }
                    }
                    Spacer()
                    if boats.count > 1 { Text("also in \(Fmt.minutes(until: boats[1].expected, from: now)) min") }
                }
                .font(.subheadline).foregroundStyle(C.muted)
            }
            .padding(14).background(C.tile, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

struct LineBadge: View {
    var line: String
    var body: some View {
        Text(line).font(.subheadline.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 4).background(C.line(line), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct TimetableView: View {
    var line: String, destination: String
    @Environment(Store.self) private var store

    var body: some View {
        let f = store.towardsHome ? store.ferriesHome : store.ferries, now = Date()
        let boats = f?.tonight(line, destination, now: now) ?? [], last = f?.lastBoat(line, destination, now: now)
        let next = boats.first { !$0.isCancelled && $0.expected >= now }
        Window("\(line) \(boats.first?.place ?? destination)", subtitle: "The rest of tonight") {
            if boats.isEmpty { Text("No more boats in the feed tonight").foregroundStyle(C.muted) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                ForEach(boats) { b in
                    VStack(spacing: 2) {
                        HStack(spacing: 3) {
                            Text(Fmt.time(b.expected)).fontWeight(.semibold).strikethrough(b.isCancelled)
                            if b.delay >= 1, !b.isCancelled { Text("+\(b.delay)").font(.caption).foregroundStyle(C.ochre) }
                        }
                        if b == last { Text("last boat").font(.caption2.weight(.bold)).foregroundStyle(C.ochre) }
                    }
                    .foregroundStyle(b.isCancelled ? C.red : C.text).frame(maxWidth: .infinity, minHeight: 46)
                    .background(b == last ? C.ochre.opacity(0.16) : C.tile, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { if b == next { RoundedRectangle(cornerRadius: 12).strokeBorder(C.emerald, lineWidth: 1.5) } }
                }
            }
        }
    }
}
