import AVKit
import SwiftUI
import WebKit

/// Every window that opens over the dashboard.
struct SheetView: View {
    var sheet: Sheet
    @Environment(Store.self) private var store

    var body: some View {
        switch sheet {
        case .tile(let id):
            if let t = store.home?.tiles.first(where: { $0.id == id }) { tile(t).presentationDetents(halfFirst).fittedOnPad() }
        case .scenes(let room): ScenesView(room: room).presentationDetents([.large]).fittedOnPad()
        case .ferry(let line, let destination): TimetableView(line: line, destination: destination).presentationDetents(halfFirst).fittedOnPad()
        case .week: Window("Next 7 days") { WeekList() }.presentationDetents(halfFirst).fittedOnPad()
        case .alerts: AlertsView().presentationDetents([.medium])
        case .guide: GuideView().presentationDetents([.medium, .large])
        case .share: ShareView().presentationDetents([.large])
        case .calendar: CalendarView().presentationDetents([.large]).largeOnPad()
        case .browse: BrowseView().presentationDetents([.large])
        case .inputs(let e):
            if let p = store.home?.players.first(where: { $0.entity == e }) { InputsView(player: p).presentationDetents([.medium]) }
        case .visualizer: VisualizerView().presentationDetents(halfFirst).fittedOnPad()
        case .settings: SettingsView(isSetup: false).presentationDetents([.large])
        }
    }

    /// Half height first on the iPhone. The iPad's windows are as tall as what's in them.
    private var halfFirst: Set<PresentationDetent> { store.isWide ? [.large] : [.medium, .large] }

    @ViewBuilder private func tile(_ t: Tile) -> some View {
        switch t.kind {
        case .cover: BlindsView(tile: t)
        case .purifier: PurifierView(tile: t)
        case .appliance: PrinterView(tile: t)
        case .media: MediaView(tile: t)
        default: LightView(tile: t)
        }
    }
}

extension View {
    @ViewBuilder func largeOnPad() -> some View {
        if #available(iOS 18.0, *) { presentationSizing(.page) } else { self }
    }
    @ViewBuilder func fittedOnPad() -> some View {
        if #available(iOS 18.0, *) { presentationSizing(.form.fitted(horizontal: false, vertical: true)) } else { self }
    }
}

/// A sheet with a title, an optional button and a close button.
struct Window<Content: View, Extra: View>: View {
    var title: String, subtitle: String?
    @ViewBuilder var extra: Extra
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, subtitle: String? = nil, @ViewBuilder extra: () -> Extra, @ViewBuilder content: () -> Content) {
        self.title = title; self.subtitle = subtitle; self.extra = extra(); self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.serif(23)).lineLimit(1).minimumScaleFactor(0.7)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(C.muted) }
                }
                Spacer()
                extra
                RoundButton(symbol: "xmark", label: "Close") { dismiss() }
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 12)
            ScrollView { VStack(alignment: .leading, spacing: 14) { content }.padding(.horizontal, 20).padding(.bottom, 30) }
        }
    }
}
extension Window where Extra == EmptyView {
    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, subtitle: subtitle, extra: { EmptyView() }, content: content)
    }
}

// MARK: lights

private let whites: [Color] = [Color(hex: 0xFF9A3C), Color(hex: 0xFFD9A8), Color(hex: 0xFFF6EA), Color(hex: 0xCFE3FF)]

private struct LightView: View {
    var tile: Tile
    @Environment(Store.self) private var store
    @State private var picked: String? // the Hue scene you tapped: Home Assistant doesn't say which one is on
    private static let swatches: [(name: String, h: Double, s: Double)] = [
        ("Red", 0, 90), ("Orange", 25, 95), ("Yellow", 50, 90), ("Green", 120, 80), ("Teal", 175, 80), ("Blue", 230, 85), ("Purple", 275, 75), ("Pink", 320, 65)]

    var body: some View {
        let low = tile.attributes["min_color_temp_kelvin"].number ?? 2000, high = tile.attributes["max_color_temp_kelvin"].number ?? 6500
        Window(tile.name, subtitle: tile.label()) {
            RoundButton(symbol: "power", label: "On or off", isOn: tile.isOn) { set(["on": .bool(!tile.isOn)]) }
        } content: {
            if tile.canDim {
                SectionTitle("Brightness", detail: tile.isOn ? "\(tile.brightness ?? 100)%" : "Off")
                BarSlider(value: tile.isOn ? Double(tile.brightness ?? 100) / 100 : 0, label: "Brightness") { v, _ in set(["brightness_pct": .number(max(1, (v * 100).rounded()))]) }
            }
            if tile.canWhite {
                SectionTitle("White")
                BarSlider(value: ((tile.kelvin ?? 2700) - low) / max(1, high - low), gradient: whites, label: "White") { v, _ in
                    set(["color_temp_kelvin": .number((low + v * (high - low)).rounded())])
                }
                Flow {
                    ForEach([("Warm", 2700.0), ("Daylight", 5000.0)], id: \.0) { name, k in
                        Chip(name, isOn: tile.isOn && tile.kelvin.map { abs($0 - k) < 100 } == true) { set(["color_temp_kelvin": .number(min(high, max(low, k)))]) }
                    }
                }
            }
            if tile.canColour {
                SectionTitle("Colour")
                ColourWheel(hue: tile.hs?.h ?? 0, saturation: tile.hs?.s ?? 0) { h, s in set(["hs_color": [.number(h), .number(s)]]) }.frame(height: 220)
                Flow(spacing: 12) {
                    ForEach(Self.swatches, id: \.name) { s in
                        Button { set(["hs_color": [.number(s.h), .number(s.s)]]) } label: {
                            Circle().fill(Color(hue: s.h / 360, saturation: s.s / 100, brightness: 0.95)).frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain).accessibilityLabel(s.name)
                    }
                }
            }
            let looks = tile.looks.filter(\.isScene), taken = Set(looks.map { $0.name.lowercased() })
            if !looks.isEmpty {
                SectionTitle("Scenes")
                Flow {
                    ForEach(looks) { l in
                        Chip(l.name, isOn: picked.map { $0 == l.id } ?? l.isActive) { picked = l.id; store.act(tile.entity, "light_scene", .string(l.id)) }
                    }
                }
            }
            if !tile.effects.isEmpty {
                SectionTitle("Effects")
                let current = tile.attributes["effect"].string ?? "off"
                Flow {
                    ForEach(["off"] + tile.effects.filter { !taken.contains($0.lowercased()) }, id: \.self) { fx in
                        Chip(fx == "off" ? "None" : Fmt.sentence(fx), isOn: fx == current || (fx == "off" && current == "None")) { set(["effect": .string(fx)]) }
                    }
                }
            }
        }
    }
    private func set(_ v: JSON) { picked = nil; store.setLight(tile.entity, v) }
}

private struct ScenesView: View {
    var room: String
    @Environment(Store.self) private var store
    @State private var left: Set<String> = [] // the lights taken out of the selection

    var body: some View {
        let lights = store.home?.lights(in: room) ?? []
        let picked = lights.filter { !left.contains($0.id) && $0.isAvailable }, lit = picked.filter(\.isOn)
        let levels = lit.compactMap(\.brightness), mean = levels.isEmpty ? nil : levels.reduce(0, +) / levels.count
        Window(room, subtitle: "Scenes") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(store.home?.scenes[room] ?? []) { s in
                    Button { store.run(s, in: room) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: Symbols.named(s.icon)).font(.title3)
                            Text(s.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(s.isActive ? C.rustLight : C.text).frame(maxWidth: .infinity, minHeight: 78)
                        .background(s.isActive ? C.tileOn : C.tile, in: RoundedRectangle(cornerRadius: 16))
                        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(s.isActive ? C.rustLight : C.edge) }
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(s.isActive ? .isSelected : [])
                }
            }
            SectionTitle("Lights")
            Flow {
                ForEach(lights) { t in
                    Chip(t.name, symbol: t.isOn ? "lightbulb.fill" : "lightbulb", isOn: !left.contains(t.id)) {
                        if left.remove(t.id) == nil { left.insert(t.id) }
                    }
                    .disabled(!t.isAvailable).opacity(t.isAvailable ? 1 : 0.4)
                }
            }
            if lights.contains(where: \.canDim) {
                SectionTitle("Brightness", detail: mean.map { "\($0)%" } ?? "Off")
                BarSlider(value: Double(mean ?? 0) / 100, label: "Brightness") { v, _ in adjust(["brightness_pct": .number(max(1, (v * 100).rounded()))]) }
                    .off(!picked.contains(where: \.canDim))
            }
            if lights.contains(where: \.canWhite) {
                SectionTitle("White")
                BarSlider(value: ((lit.compactMap(\.kelvin).first ?? 2700) - 2000) / 4500, gradient: whites, label: "White") { v, _ in
                    adjust(["color_temp_kelvin": .number((2000 + v * 4500).rounded())])
                }
                .off(!picked.contains(where: \.canWhite))
            }
            if lights.contains(where: \.canColour) {
                let c = lit.first(where: \.canColour)?.hs
                SectionTitle("Colour")
                ColourWheel(hue: c?.h ?? 0, saturation: c?.s ?? 0) { h, s in adjust(["hs_color": [.number(h), .number(s)]]) }
                    .frame(height: 220).off(!picked.contains(where: \.canColour))
            }
            Chip("All off", symbol: "power", isOn: false) { store.setRoom(room, on: false) }
        }
    }
    private func adjust(_ v: JSON) {
        store.adjust(room, (store.home?.lights(in: room) ?? []).filter { !left.contains($0.id) && $0.isAvailable }, v)
    }
}
private extension View {
    func off(_ isOff: Bool) -> some View { opacity(isOff ? 0.35 : 1).allowsHitTesting(!isOff) }
}

// MARK: blinds

private struct BlindsView: View {
    var tile: Tile
    @Environment(Store.self) private var store
    @State private var moved: [String: Double] = [:] // where you put them; the motors take a while

    var body: some View {
        let blinds = tile.blinds, open = blinds.filter(\.isOpen).count
        let all = blinds.isEmpty ? tile.position : blinds.map { moved[$0.id] ?? $0.position }.reduce(0, +) / Double(blinds.count)
        Window(tile.name, subtitle: blinds.isEmpty ? tile.label() : open == blinds.count ? "All open" : open == 0 ? "All closed" : "\(open) of \(blinds.count) open") {
            slider(blinds.isEmpty ? "Open" : "All blinds", "all", all) { p in
                for b in blinds { moved[b.id] = p }
                store.setBlind(tile.entity, p, single: false)
            }
            ForEach(blinds) { b in slider(b.name, b.id, b.position) { store.setBlind(b.id, $0, single: true) } }
            HStack {
                Chip("Close", symbol: "chevron.down", isOn: false) { go(0, "close") }
                Chip("Open", symbol: "chevron.up", isOn: false) { go(100, "open") }
            }
        }
    }
    /// The blinds move when you let go, so the motors aren't sent a stream of positions.
    @ViewBuilder private func slider(_ name: String, _ key: String, _ position: Double, _ done: @escaping (Double) -> Void) -> some View {
        let p = moved[key] ?? position
        SectionTitle(name, detail: "\(Int(p.rounded()))%")
        BarSlider(value: p / 100, fill: C.emerald, label: name) { v, isDone in
            let step = (v * 20).rounded() * 5
            moved[key] = step
            if key != "all" { moved["all"] = nil }
            if isDone { done(step) }
        }
    }
    private func go(_ p: Double, _ action: String) {
        moved["all"] = p
        for b in tile.blinds { moved[b.id] = p }
        store.act(tile.entity, action)
    }
}

// MARK: purifier, projector

private struct Reading: View {
    var value: String, label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.serif(28))
            Text(label).font(.caption).foregroundStyle(C.muted)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(C.tile, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct WarningBox: View {
    var title: String, sub: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(C.ochre)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                if !sub.isEmpty { Text(sub).foregroundStyle(C.muted) }
            }
            .font(.subheadline)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(C.ochre.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct PurifierView: View {
    var tile: Tile
    @Environment(Store.self) private var store
    var body: some View {
        Window(tile.name, subtitle: tile.purifierMode) {
            RoundButton(symbol: "power", label: "On or off", isOn: tile.isOn) { store.tap(tile) }
        } content: {
            if let p = tile.problem { WarningBox(title: p.title, sub: p.sub) }
            HStack(spacing: 10) {
                if let p = tile.pm25 { Reading(value: JSON.number(p.value).text ?? "", label: "PM2.5 \(p.unit)") }
                if let a = tile.allergen { Reading(value: "\(Int(a.value))", label: "Allergen index · \(a.word)") }
            }
            if !tile.presets.isEmpty {
                SectionTitle("Mode")
                Flow {
                    ForEach(tile.presets, id: \.self) { m in
                        Chip(Fmt.sentence(m), isOn: tile.isOn && tile.attributes["preset_mode"].string == m) { store.act(tile.entity, "preset", .string(m)) }
                    }
                }
            }
        }
    }
}

private struct MediaView: View {
    var tile: Tile
    @Environment(Store.self) private var store
    @State private var volume: Double?
    var body: some View {
        let sources = tile.attributes["source_list"].strings, v = volume ?? tile.attributes["volume_level"].number ?? 0
        Window(tile.name, subtitle: tile.label(sourceLabels: store.config["sourceLabels"])) {
            RoundButton(symbol: "power", label: "Turn off", isOn: tile.isOn) { store.tap(tile); store.sheet = nil }
        } content: {
            SectionTitle("Volume", detail: "\(Int((v * 100).rounded()))")
            BarSlider(value: v, label: "Volume") { x, done in volume = x; if done { store.act(tile.entity, "volume", .number(x)) } }
            if sources.count > 1 {
                SectionTitle("Input")
                Flow {
                    ForEach(sources, id: \.self) { s in
                        Chip(Tile.source(s, store.config["sourceLabels"]), isOn: s == tile.attributes["source"].string) { store.act(tile.entity, "source", .string(s)) }
                    }
                }
            }
        }
    }
}

// MARK: 3D printer

private struct PrinterView: View {
    var tile: Tile
    @Environment(Store.self) private var store

    var body: some View {
        let p = tile.j["printer"], a = Appliance(tile)
        Window(tile.name, subtitle: a.label) {
            RoundButton(symbol: p["light"].string == "on" ? "lightbulb.fill" : "lightbulb", label: "Chamber light", isOn: p["light"].string == "on") {
                if let e = p["lightEntity"].string { store.act(e, "toggle") }
            }
        } content: {
            ForEach(p["errors"].strings, id: \.self) { WarningBox(title: "Needs attention", sub: $0) }
            if p["camera"].bool == true { CameraView(entity: tile.entity) }
            if let task = p["task"].text, !["unknown", "unavailable", ""].contains(task) {
                HStack(spacing: 14) {
                    if p["cover"].string != nil { Artwork(path: p["cover"].string, symbol: "cube", size: 72) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(task).font(.subheadline.weight(.semibold)).lineLimit(2)
                        if a.isRunning, let end = a.end {
                            Text("\(Fmt.minutesLeft(until: end)) · ready \(Fmt.time(end))").font(.caption).foregroundStyle(C.muted)
                        }
                        if let f = a.fraction { Progress(value: f) }
                    }
                }
            }
            HStack(spacing: 10) {
                Reading(value: Fmt.degrees(p["nozzle"].list.first?.number), label: "Nozzle" + target(p["nozzle"]))
                Reading(value: Fmt.degrees(p["bed"].list.first?.number), label: "Bed" + target(p["bed"]))
                Reading(value: Fmt.degrees(p["chamber"].number), label: "Chamber")
            }
            if !p["trays"].list.isEmpty {
                SectionTitle("AMS", detail: p["humidity"].number.map { "Humidity \(Int($0.rounded()))%" })
                HStack(alignment: .top, spacing: 8) { ForEach(Array(p["trays"].list.enumerated()), id: \.offset) { _, s in spool(s) } }
            }
            if !p["external"].isNull { SectionTitle("External spool"); spool(p["external"]).frame(maxWidth: 120) }
        }
    }
    private func target(_ j: JSON) -> String {
        let l = j.list
        guard l.count > 1, let t = l[1].number, t > 0 else { return "" }
        return " · to \(Fmt.degrees(t))"
    }
    private func spool(_ s: JSON) -> some View {
        let empty = s["empty"].bool == true, left = s["remain"].number
        return VStack(spacing: 5) {
            Circle().fill(Color(css: s["color"].string) ?? .clear).overlay { Circle().strokeBorder(C.text.opacity(0.25)) }.frame(width: 30, height: 30)
            Text(empty ? "Empty" : s["type"].text ?? "").font(.caption.weight(.semibold))
            if !empty, let name = s["name"].text { Text(name).font(.caption2).foregroundStyle(C.muted).lineLimit(2).multilineTextAlignment(.center) }
            if !empty, let left { Progress(value: left / 100).padding(.horizontal, 8) }
            Text(left.map { "\(Int($0))%" } ?? "–").font(.caption2).foregroundStyle(C.muted).opacity(empty ? 0 : 1)
        }
        .padding(.vertical, 10).frame(maxWidth: .infinity).background(C.tile, in: RoundedRectangle(cornerRadius: 14))
        .overlay { if s["active"].bool == true { RoundedRectangle(cornerRadius: 14).strokeBorder(C.rustLight, lineWidth: 1.5) } }
    }
}

/// The printer's camera: a still straight away, then live video once Home Assistant has it running.
private struct CameraView: View {
    var entity: String
    @State private var player: AVPlayer?
    @State private var still = Date()

    var body: some View {
        ZStack {
            Color.black
            AsyncImage(url: API.url("/api/printer/camera?entity=\(API.query(entity))&t=\(Int(still.timeIntervalSince1970))")) { p in
                if let image = p.image { image.resizable().scaledToFit() }
                else { Text(p.error == nil ? "Connecting to the camera…" : "Camera not answering").font(.footnote).foregroundStyle(C.muted) }
            }
            if let player { VideoPlayer(player: player) }
        }
        .aspectRatio(16 / 9, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 16))
        .task {
            // a dropped video gets one fresh start
            for _ in 0..<2 {
                guard let p = await video() else { break }
                player = p
                var stuck = 0
                while !Task.isCancelled, p.currentItem?.status != .failed, stuck < 5 {
                    try? await Task.sleep(for: .seconds(3))
                    stuck = p.timeControlStatus == .waitingToPlayAtSpecifiedRate ? stuck + 1 : 0
                }
                p.pause()
                player = nil
                still = Date()
            }
            // no video: a new still every minute
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                still = Date()
            }
        }
        .onDisappear { player?.pause(); player = nil }
    }

    private func video() async -> AVPlayer? {
        guard let j = try? await API.get("/api/printer/stream?entity=" + API.query(entity)), let url = API.url(j["url"].string) else { return nil }
        let item = AVPlayerItem(url: url), p = AVPlayer(playerItem: item)
        p.isMuted = true
        p.play()
        for _ in 0..<30 where item.status == .unknown && !Task.isCancelled { try? await Task.sleep(for: .seconds(0.5)) }
        if item.status == .readyToPlay, !Task.isCancelled { return p }
        p.pause()
        return nil
    }
}

// MARK: alerts, switches, Wi-Fi

struct AlertRow: View {
    var alert: Store.Alert
    private var colour: Color {
        switch alert.level {
        case .warning: return C.ochre
        case .offline: return C.muted
        case .done: return C.emerald
        case .info: return C.blue
        }
    }
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: alert.symbol).font(.title3).foregroundStyle(colour).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(alert.title).font(.subheadline.weight(.semibold))
                if !alert.sub.isEmpty { Text(alert.sub).font(.caption).foregroundStyle(C.muted) }
                if let f = alert.fraction { Progress(value: f) }
            }
            Spacer(minLength: 0)
        }
        .padding(14).background(colour.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct AlertsView: View {
    @Environment(Store.self) private var store
    var body: some View {
        let list = store.alerts().filter { $0.level == .warning || $0.level == .offline }
        Window("Warnings") {
            if list.isEmpty { Text("All clear").foregroundStyle(C.muted) }
            ForEach(list) { AlertRow(alert: $0) }
        }
    }
}

private struct GuideView: View {
    @Environment(Store.self) private var store
    var body: some View {
        Window("Switches", subtitle: "What each button does") {
            ForEach(Array(store.config["switchGuide"].list.enumerated()), id: \.offset) { _, sw in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(sw["name"].text ?? "").font(.headline)
                        if let room = sw["room"].text { Text(room).font(.subheadline).foregroundStyle(C.muted) }
                    }
                    ForEach(Array(sw["buttons"].list.enumerated()), id: \.offset) { _, b in
                        HStack(alignment: .top) {
                            Text(b["button"].text ?? "").fontWeight(.semibold).foregroundStyle(C.emerald).frame(width: 80, alignment: .leading)
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach([("press", "Press"), ("double", "Double press"), ("hold", "Hold")], id: \.0) { k, label in
                                    if let does = b[k].text, !does.isEmpty {
                                        Text(label).font(.caption).foregroundStyle(C.muted)
                                        Text(does)
                                    }
                                }
                            }
                        }
                        .font(.subheadline)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(C.tile, in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }
}

private struct ShareView: View {
    @Environment(Store.self) private var store
    private let ink = Color(hex: 0x1D2420)
    var body: some View {
        Window("Join the Wi-Fi") {
            ForEach(Array(store.config["share"].list.enumerated()), id: \.offset) { i, s in
                VStack(spacing: 10) {
                    SVG(url: API.url("/api/qr?i=\(i)")).frame(width: 260, height: 260).accessibilityLabel("QR code")
                    Text(s["title"].text ?? "").font(.serif(24, .bold))
                    if let sub = s["subtitle"].text, !sub.isEmpty { Text(sub).font(.subheadline).opacity(0.7) }
                    VStack(alignment: .leading, spacing: 8) {
                        if let n = s["ssid"].text { row("Network", n, .title3.weight(.semibold)) }
                        if let p = s["password"].text { row("Password", p, .system(.title3, design: .monospaced)) }
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: 0xE5DDCD), in: RoundedRectangle(cornerRadius: 14))
                }
                .foregroundStyle(ink).padding(24).frame(maxWidth: 360).background(Color(hex: 0xF3EDE2), in: RoundedRectangle(cornerRadius: 28))
                .frame(maxWidth: .infinity)
            }
        }
        // don't leave the password up all evening
        .task { try? await Task.sleep(for: .seconds(180)); if !Task.isCancelled { store.sheet = nil } }
    }
    private func row(_ label: String, _ value: String, _ font: Font) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased()).font(.caption.weight(.semibold)).opacity(0.6)
            Text(value).font(font).textSelection(.enabled)
        }
    }
}

/// The dashboard draws its QR codes as SVG, which only a web view can show.
private struct SVG: UIViewRepresentable {
    var url: URL?
    func makeUIView(context: Context) -> WKWebView {
        let v = WKWebView()
        v.isOpaque = false; v.backgroundColor = .clear; v.scrollView.isScrollEnabled = false; v.isUserInteractionEnabled = false
        if let url {
            v.loadHTMLString("<meta name=viewport content='width=device-width'><body style='margin:0'><img style='width:100%' src='\(url.path())?\(url.query() ?? "")'>", baseURL: url)
        }
        return v
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
