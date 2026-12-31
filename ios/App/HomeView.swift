import SwiftUI

struct HomeView: View {
    var inPanel = false
    @Environment(Store.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                heading
                if let home = store.home {
                    ForEach(home.rooms, id: \.self) { RoomSection(room: $0, home: home, isWide: inPanel) }
                } else if store.errors["Home"] == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
                StatusLines()
            }
            .padding(16)
        }
        .refreshable { await store.reload() }
    }

    private var heading: some View {
        HStack(spacing: 10) {
            Text("Home").font(.serif(24))
            if let t = store.home?.indoor {
                Menu {
                    ForEach(store.home?.indoorRooms ?? [], id: \.name) { Text("\($0.name): \($0.temp, specifier: "%.1f")°") }
                } label: {
                    Label("\(t, specifier: "%.1f")°", systemImage: "thermometer.medium").font(.subheadline.weight(.semibold)).foregroundStyle(C.muted)
                }
            }
            Spacer(minLength: 0)
            AlertButton()
            if store.plan != nil { RoundButton(symbol: "map", label: "Floor plan") { store.showsPlan = true } }
            RoundButton(symbol: "calendar", label: "Shared calendar") { store.sheet = .calendar }
            Menu {
                if !store.config["switchGuide"].list.isEmpty { Button("What the switches do", systemImage: "info.circle") { store.sheet = .guide } }
                if !store.config["share"].list.isEmpty { Button("Wi-Fi QR code", systemImage: "qrcode") { store.sheet = .share } }
                Button("Settings", systemImage: "gearshape") { store.sheet = .settings }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 17, weight: .medium)).foregroundStyle(C.emerald)
                    .frame(width: 40, height: 40).background(C.tile, in: Circle())
            }
            .accessibilityLabel("More")
        }
    }
}

/// Only there while something is wrong.
struct AlertButton: View {
    @Environment(Store.self) private var store
    var body: some View {
        let n = store.alerts().filter { $0.level == .warning || $0.level == .offline }.count
        if n > 0 {
            Button { store.sheet = .alerts } label: {
                HStack(spacing: 4) { Image(systemName: "exclamationmark.triangle"); if n > 1 { Text("\(n)") } }
                    .font(.subheadline.weight(.bold)).foregroundStyle(C.ochre).padding(.horizontal, 12).frame(height: 40)
                    .background(C.ochre.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain).accessibilityLabel("\(n) warnings")
        }
    }
}

struct StatusLines: View {
    @Environment(Store.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(store.errors.sorted { $0.key < $1.key }, id: \.key) { Text("\($0.key): \($0.value)").foregroundStyle(C.red) }
            if store.home?.isDemo == true { Text("Demo data: the dashboard isn't connected to Home Assistant").foregroundStyle(C.muted) }
        }
        .font(.footnote)
    }
}

private struct RoomSection: View {
    var room: String, home: Home, isWide: Bool
    @Environment(Store.self) private var store

    var body: some View {
        let lights = home.lights(in: room), on = home.anyLightOn(in: room), scenes = home.scenes[room] ?? []
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(room.uppercased()).font(.footnote.weight(.bold)).kerning(0.6).foregroundStyle(C.emerald)
                Spacer()
                if !lights.isEmpty {
                    if !scenes.isEmpty { pill("Scenes", "sparkles", scenes.contains(where: \.isActive)) { store.sheet = .scenes(room) } }
                    pill(on ? "All off" : "All on", "power", on) { store.setRoom(room, on: !on) }
                }
            }
            .frame(minHeight: 34).padding(.top, 6)
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                if run[0].isWide { WideTile(tile: run[0]) }
                else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(run) { TileView(tile: $0, isWide: isWide) }
                    }
                }
            }
        }
    }

    /// Small tiles share a grid; a wide one gets its own row, in the order they're set up.
    private var runs: [[Tile]] {
        home.tiles(in: room).reduce(into: []) { out, t in
            if !t.isWide, let last = out.last, !last[0].isWide { out[out.count - 1].append(t) } else { out.append([t]) }
        }
    }

    private func pill(_ text: String, _ symbol: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: symbol).font(.footnote.weight(.semibold)).foregroundStyle(isOn ? C.rustLight : C.muted)
                .padding(.horizontal, 12).frame(height: 34).background(isOn ? C.tileOn : C.tile, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Tap to use it, press and hold for more.
private struct Pressable: ViewModifier {
    var tile: Tile
    @Environment(Store.self) private var store
    @State private var isPressed = false
    @State private var holds = 0

    func body(content: Content) -> some View {
        content
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .scaleEffect(isPressed ? 0.96 : 1).animation(.easeOut(duration: 0.15), value: isPressed)
            .onTapGesture { store.tap(tile) }
            .onLongPressGesture(minimumDuration: 0.4) { open() } onPressingChanged: { isPressed = $0 }
            .sensoryFeedback(.impact(weight: .medium), trigger: holds)
            .sensoryFeedback(.selection, trigger: tile.isOn)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityAction { store.tap(tile) }
            .accessibilityAction(named: "More") { open() }
    }
    private func open() {
        guard tile.hasDetails, tile.isAvailable else { return }
        holds += 1
        store.sheet = .tile(tile.id)
    }
}

private struct TileView: View {
    var tile: Tile, isWide: Bool
    @Environment(Store.self) private var store

    var body: some View {
        let on = tile.isOn, armed = store.armedLock == tile.id
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                Image(systemName: tile.symbol).font(.system(size: 20)).foregroundStyle(on ? C.rustLight : C.emerald).frame(height: 24)
                Spacer(minLength: 0)
                if tile.hasDetails { Image(systemName: "ellipsis").font(.caption).foregroundStyle(C.muted) }
            }
            Spacer(minLength: 4)
            Text(tile.name).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
            Text(armed ? "Tap again to unlock" : tile.label(sourceLabels: store.config["sourceLabels"]))
                .font(.caption).foregroundStyle(armed ? C.ochre : on ? C.rustLight : C.muted).lineLimit(armed ? 2 : 1).minimumScaleFactor(0.8)
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .background(on ? C.tileOn : C.tile, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(armed ? C.ochre : C.edge) }
        .opacity(tile.isAvailable ? 1 : 0.5)
        .modifier(Pressable(tile: tile))
    }
}

private struct WideTile: View {
    var tile: Tile
    @Environment(Store.self) private var store
    @State private var picksTime = false

    var body: some View {
        switch tile.kind {
        case .climate: climate
        case .appliance: appliance
        default: row(label: tile.label(), isOn: tile.isOn, isWarning: tile.problem != nil).modifier(Pressable(tile: tile)).tileBack(on: tile.isOn, warning: tile.problem != nil)
        }
    }

    private func row(label: String, isOn: Bool, isWarning: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: tile.symbol).font(.system(size: 22)).foregroundStyle(isWarning ? C.ochre : isOn ? C.rustLight : C.emerald).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.name).font(.subheadline.weight(.semibold))
                Text(label).font(.caption).monospacedDigit().foregroundStyle(isWarning ? C.ochre : isOn ? C.rustLight : C.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(14).opacity(tile.isAvailable ? 1 : 0.5)
    }

    private var climate: some View {
        let target = tile.attributes["temperature"].number
        return HStack(spacing: 0) {
            row(label: tile.label(), isOn: false)
            step("minus", "Lower", target.map { $0 - 0.5 })
            Text(target.map { "\(JSON.number($0).text ?? "")°" } ?? "--").font(.serif(26)).monospacedDigit().frame(minWidth: 76)
            step("plus", "Higher", target.map { $0 + 0.5 })
        }
        .padding(.trailing, 14).tileBack(on: false)
    }
    private func step(_ symbol: String, _ label: String, _ to: Double?) -> some View {
        Button { if let to { store.setTemperature(tile, to) } } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).background(C.panel, in: Circle())
        }
        .buttonStyle(.plain).disabled(to == nil).accessibilityLabel(label)
    }

    private var appliance: some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let a = Appliance(tile, now: time.date), cleared = store.isDismissed(tile, a)
            let warns = a.warning != nil || (a.hasFailed && !cleared), lit = a.isRunning || (a.isDone && !cleared)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    row(label: text(a, time.date, cleared), isOn: lit, isWarning: warns).modifier(Pressable(tile: tile))
                    ForEach(Array(a.controls.enumerated()), id: \.offset) { _, c in control(c) }
                }
                .padding(.trailing, a.controls.isEmpty ? 0 : 12)
                if a.isRunning, let f = a.fraction { Progress(value: f).padding(.horizontal, 14).padding(.bottom, 12) }
                if picksTime, a.controls.contains(.readyBy) { times(a, time.date) }
            }
            .tileBack(on: lit, warning: warns)
        }
    }
    private func text(_ a: Appliance, _ now: Date, _ cleared: Bool) -> String {
        if let w = a.warning { return w + (a.warningDetail.map { " · " + $0 } ?? "") }
        if a.isDone && !cleared { return a.label + " · tap to clear" }
        guard let end = a.end else { return a.label }
        let left = a.isExact ? Fmt.clock(end.timeIntervalSince(now)) + " left" : Fmt.minutesLeft(until: end, from: now)
        return "\(a.label) · \(left) · ready \(Fmt.time(end))"
    }
    @ViewBuilder private func control(_ c: Appliance.Control) -> some View {
        switch c {
        case .start: Chip("Start", symbol: "play.fill", isOn: true) { run("start") }
        case .resume: Chip("Resume", symbol: "play.fill", isOn: true) { run("start") }
        case .pause: Chip("Pause", symbol: "pause.fill", isOn: false) { run("stop") }
        case .cancel: Chip("Cancel", isOn: false) { run("stop") }
        case .readyBy: Chip("Ready by…", isOn: picksTime) { picksTime.toggle() }
        }
    }
    private func times(_ a: Appliance, _ now: Date) -> some View {
        Flow {
            ForEach([3, 4, 5, 6, 7, 8, 9, 10, 12, 14].filter { $0 <= a.maxDelay }, id: \.self) { h in
                Chip("\(Fmt.time(now.addingTimeInterval(Double(h) * 3600))) · \(h) h", isOn: false) { run("start", hours: h) }
            }
        }
        .padding([.horizontal, .bottom], 14)
    }
    private func run(_ op: String, hours: Int = 0) {
        picksTime = false
        store.act(tile.entity, "appliance", ["op": .string(op), "hours": .number(Double(hours))])
    }
}

private extension View {
    func tileBack(on: Bool, warning: Bool = false) -> some View {
        background(warning ? C.ochre.opacity(0.13) : on ? C.tileOn : C.tile, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(warning ? C.ochre.opacity(0.4) : C.edge) }
    }
}
