import SwiftUI
import WidgetKit
import AppIntents

/// Ferries and weather, as on the dashboard's Now screen.
struct NowWidgetView: View {
    var ferries: Ferries?
    var weather: Weather?
    var home: Home?
    var towardsHome: Bool
    var message: String?
    var date: Date
    var family: WidgetFamily

    /// Lines with a boat still to come, Centraal first.
    private var lines: [Ferries.Line] { (ferries?.lines(now: date) ?? []).filter { !$0.upcoming(date).isEmpty } }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemSmall: small
        case .systemMedium: medium
        default: large
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            header(13)
            boats { l in
                HStack(spacing: 7) {
                    badge(l.line)
                    VStack(alignment: .leading, spacing: 0) {
                        minutes(l, 19)
                        Text(shortPlace(l)).font(.system(size: 11)).foregroundStyle(C.muted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                current(30)
                Spacer(minLength: 0)
                if let r = weather?.rainSummary(date) {
                    Text(r.text).font(.system(size: 11, weight: .semibold)).foregroundStyle(r.isWet ? C.blue : C.muted).lineLimit(3).minimumScaleFactor(0.8)
                }
                if let t = home?.indoor { Text("\(Fmt.degrees(t)) inside").font(.system(size: 11)).foregroundStyle(C.muted) }
            }
            .frame(width: 104, alignment: .leading)
            VStack(alignment: .leading, spacing: 7) {
                header(14)
                boats { card($0) }
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top) {
                current(36)
                Spacer()
                if let t = home?.indoor {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Inside").font(.system(size: 12)).foregroundStyle(C.muted)
                        Text(Fmt.degrees(t)).font(.serif(20)).foregroundStyle(C.text)
                    }
                }
            }
            if let w = weather {
                let r = w.rainSummary(date)
                Text(r.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(r.isWet ? C.blue : C.muted)
                if r.isWet { RainBars(rain: w.rain, step: w.rainStep, now: date).frame(height: 30) }
                HStack(spacing: 4) {
                    ForEach(w.nextHours(date, 6)) { h in
                        VStack(spacing: 3) {
                            Text(Fmt.hour(h.time) + "h").foregroundStyle(C.muted)
                            Image(systemName: Weather.sky(h.code, isDay: h.isDay).symbol).font(.system(size: 15)).foregroundStyle(C.emerald).frame(height: 18)
                            Text(Fmt.degrees(h.temp)).fontWeight(.semibold).foregroundStyle(C.text)
                        }
                        .font(.system(size: 12)).frame(maxWidth: .infinity)
                    }
                }
            }
            header(16)
            boats { card($0) }
        }
    }

    private func header(_ size: CGFloat) -> some View {
        HStack {
            Text(towardsHome ? "To NDSM" : "From NDSM").font(.system(size: size, weight: .bold)).foregroundStyle(C.emerald)
            Spacer(minLength: 0)
            Button(intent: FlipFerriesIntent()) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 12, weight: .bold)).foregroundStyle(C.muted)
                    .padding(6).background(C.tile, in: Circle())
            }
            .buttonStyle(.plain).accessibilityLabel(towardsHome ? "Show boats from NDSM" : "Show boats to NDSM")
        }
    }

    @ViewBuilder private func boats<V: View>(@ViewBuilder _ row: @escaping (Ferries.Line) -> V) -> some View {
        if lines.isEmpty {
            Text(message ?? (ferries == nil ? "Loading" : "No boats in the timetable")).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(C.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ForEach(lines.prefix(2)) { row($0) }
        }
    }

    private func card(_ l: Ferries.Line) -> some View {
        let next = l.upcoming(date)
        return HStack(spacing: 9) {
            badge(l.line)
            VStack(alignment: .leading, spacing: 1) {
                Text(shortPlace(l)).font(.system(size: 13, weight: .semibold)).foregroundStyle(C.text)
                if let b = next.first {
                    (Text(Fmt.time(b.expected)).foregroundColor(C.muted) + Text(b.delay >= 1 ? " +\(b.delay)" : "").foregroundColor(C.ochre)).font(.system(size: 12))
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                minutes(l, 17)
                if next.count > 1 { Text("then \(Fmt.time(next[1].expected))").font(.system(size: 11)).foregroundStyle(C.muted) }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.tile, in: RoundedRectangle(cornerRadius: 13))
    }

    private func current(_ size: CGFloat) -> some View {
        let sky = weather.map { Weather.sky($0.code, isDay: $0.isDay) }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: sky?.symbol ?? "cloud").font(.system(size: size * 0.72)).foregroundStyle(C.emerald)
                Text(Fmt.degrees(weather?.temp)).font(.serif(size)).foregroundStyle(C.text)
            }
            Text(sky?.text ?? "No weather yet").font(.system(size: 12)).foregroundStyle(C.muted).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func badge(_ line: String) -> some View {
        Text(line).font(.system(size: 13, weight: .bold)).foregroundStyle(C.text)
            .frame(width: 34, height: 24).background(C.line(line), in: RoundedRectangle(cornerRadius: 7))
    }
    private func minutes(_ l: Ferries.Line, _ size: CGFloat) -> some View {
        Text(inMinutes(l)).font(.system(size: size, weight: .bold)).monospacedDigit().foregroundStyle(C.text)
    }
    private func inMinutes(_ l: Ferries.Line) -> String {
        guard let b = l.upcoming(date).first else { return "–" }
        let m = Fmt.minutes(until: b.expected, from: date)
        return m <= 0 ? "now" : m < 100 ? "in \(m) min" : Fmt.time(b.expected)
    }
    private func shortPlace(_ l: Ferries.Line) -> String { l.place.replacingOccurrences(of: " Station", with: "") }

    // MARK: Lock Screen
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -1) {
                Text(lines.first?.line ?? "Ferry").font(.system(size: 12, weight: .semibold))
                Text(lines.first.flatMap { $0.upcoming(date).first }.map { "\(max(0, Fmt.minutes(until: $0.expected, from: date)))" } ?? "–").font(.system(size: 20, weight: .bold))
                Text("min").font(.system(size: 10))
            }
        }
    }
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if lines.isEmpty { Text("Ferries").font(.headline); Text(message ?? "No boats soon") }
            ForEach(lines.prefix(2)) { l in
                HStack(spacing: 5) {
                    Text(l.line).bold()
                    Text(shortPlace(l))
                    Spacer(minLength: 0)
                    Text(inMinutes(l)).bold()
                }
                .font(.system(size: 14)).lineLimit(1).minimumScaleFactor(0.7)
            }
            if let w = weather { Text("\(Fmt.degrees(w.temp)) \(Weather.sky(w.code, isDay: w.isDay).text)").font(.system(size: 13)).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var inline: Text {
        guard let l = lines.first else { return Text("No ferry soon") }
        return Text("\(Image(systemName: "ferry")) \(l.line) \(inMinutes(l))")
    }
}

/// Rain for the next 2 hours, with a dashed line at each half hour.
struct RainBars: View {
    var rain: [Weather.Rain]
    var step: TimeInterval
    var now: Date

    var body: some View {
        Canvas { ctx, size in
            let pts = rain.filter { $0.time > now.addingTimeInterval(-300) }
            guard let first = pts.first else { return }
            let w = size.width / CGFloat(pts.count)
            for m in [30.0, 60, 90] {
                let x = (now.addingTimeInterval(m * 60).timeIntervalSince(first.time)) / (Double(pts.count) * step) * size.width
                guard x > 2, x < size.width - 2 else { continue }
                var p = Path()
                p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(C.text.opacity(m == 60 ? 0.28 : 0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            for (i, r) in pts.enumerated() where r.mm > 0 {
                let f = Weather.barHeight(r.mm), h = max(3, f * (size.height - 4))
                let bar = CGRect(x: CGFloat(i) * w + 1, y: size.height - h, width: max(1, w - 2), height: h)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(C.blue.opacity(0.45 + f * 0.55)))
            }
        }
        .accessibilityHidden(true)
    }
}
