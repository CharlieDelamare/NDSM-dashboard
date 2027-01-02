import SwiftUI

/// The iPad's screensaver: a dim clock with the weather, the boats and what's playing. Tap to wake.
struct SaverView: View {
    @Environment(Store.self) private var store
    @AppStorage("dimScreen") private var dims = true
    @State private var shift = CGSize.zero
    @State private var brightness: CGFloat?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { t in
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 50) {
                    HStack(alignment: .top, spacing: 60) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Fmt.time(t.date)).font(.serif(170, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                            Text(Fmt.longDay(t.date)).font(.serif(30, .regular)).foregroundStyle(C.muted)
                        }
                        VStack(spacing: 10) { ForEach(store.alerts(t.date).prefix(4)) { AlertRow(alert: $0) } }.frame(maxWidth: 360)
                    }
                    HStack(alignment: .top, spacing: 60) { weather(t.date); boats(t.date); music }
                }
                .padding(60).foregroundStyle(C.text.opacity(0.8)).offset(shift)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { store.touched(); store.saverOn = false }
        .accessibilityAddTraits(.isButton).accessibilityLabel("Screensaver. Tap to wake.")
        .onAppear {
            guard dims else { return }
            brightness = UIScreen.main.brightness
            UIScreen.main.brightness = min(UIScreen.main.brightness, 0.12)
        }
        .onDisappear { if let brightness { UIScreen.main.brightness = brightness } }
        // move a little every minute, so nothing sits in one place all night
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                withAnimation(.easeInOut(duration: 3)) { shift = CGSize(width: .random(in: -50...50), height: .random(in: -35...35)) }
            }
        }
    }

    private func column<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(C.muted)
            content()
        }
    }
    @ViewBuilder private func weather(_ now: Date) -> some View {
        if let w = store.weather {
            let rain = w.rainSummary(now)
            column("Outside") {
                HStack { Image(systemName: Weather.sky(w.code, isDay: w.isDay).symbol).foregroundStyle(C.emerald); Text(Fmt.degrees(w.temp)) }.font(.serif(40))
                if let low = w.min, let high = w.max { Text("\(Int(low.rounded()))–\(Fmt.degrees(high)) today").foregroundStyle(C.muted) }
                Text(rain.text).foregroundStyle(rain.isWet ? C.blue : C.muted)
                if let s = w.sunset, s > now, s.timeIntervalSince(now) <= 3600 { Label("Sunset \(Fmt.time(s))", systemImage: "sunset").foregroundStyle(C.ochre) }
            }
        }
    }
    @ViewBuilder private func boats(_ now: Date) -> some View {
        let lines = store.ferries?.lines(now: now).filter { !$0.upcoming(now).isEmpty } ?? []
        if !lines.isEmpty {
            column("Ferry") {
                ForEach(lines) { l in
                    let b = l.upcoming(now)[0], m = Fmt.minutes(until: b.expected, from: now)
                    HStack(spacing: 12) {
                        LineBadge(line: l.line)
                        Text(m <= 0 ? "now" : "\(m) min").font(.title2.weight(.semibold)).monospacedDigit()
                        Text(Fmt.time(b.expected)).foregroundStyle(C.muted)
                    }
                }
            }
        }
    }
    @ViewBuilder private var music: some View {
        let playing = (store.home?.players.nowPlaying ?? []).filter { $0[0].state == "playing" }
        if !playing.isEmpty {
            column("Playing") {
                ForEach(playing, id: \.[0].entity) { g in
                    HStack(spacing: 14) {
                        Artwork(path: g.lazy.compactMap(\.art).first, size: 60).opacity(0.7)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g[0].title ?? "").font(.headline)
                            Text(g[0].artist ?? "").foregroundStyle(C.muted)
                            Text(g.map(\.name).joined(separator: " + ")).font(.footnote).foregroundStyle(C.muted)
                        }
                        .lineLimit(1)
                    }
                }
            }
        }
    }
}
