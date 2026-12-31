import SwiftUI
import WidgetKit
import AppIntents

/// One room in the dashboard's look: its tiles, its scenes and all its lights at once.
/// It lives here rather than with the widgets so the app can draw it too, for screenshots.
struct RoomWidgetView: View {
    var room: String
    var home: Home?
    var message: String?
    var family: WidgetFamily

    private var tiles: [Tile] { (home?.tiles(in: room) ?? []).filter { [.toggle, .cover, .scene].contains($0.kind) } }
    private var scenes: [LightScene] { home?.scenes[room] ?? [] }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: Text(summary)
        default:
            if home == nil { WidgetNotice(title: room, message: message ?? "Connecting") } else { tilesView }
        }
    }

    @ViewBuilder private var tilesView: some View {
        let small = family == .systemSmall, large = family == .systemLarge || family == .systemExtraLarge
        let sceneRows = min(2, (scenes.count + 2) / 3)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(room).font(.system(size: small ? 13 : 16, weight: .bold)).foregroundStyle(C.emerald).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if !(home?.lights(in: room).isEmpty ?? true) { allButton(iconOnly: small) }
            }
            if tiles.isEmpty { Text("Nothing to control here").font(.footnote).foregroundStyle(C.muted) }
            if large {
                // everything else has a fixed height, so the tiles get exactly what's left
                GeometryReader { g in
                    let plan = RoomGrid(count: tiles.count, columns: family == .systemExtraLarge ? 4 : 2, height: g.size.height)
                    WidgetGrid(items: plan.cells(tiles), columns: plan.columns) { cell in
                        switch cell {
                        case .tile(let t): tileButton(t, compact: false, inLine: plan.inLine)
                        case .more(let n): moreCell(n)
                        }
                    }
                }
            } else {
                let columns = small ? 2 : 3
                WidgetGrid(items: Array(tiles.prefix(columns * 2)), columns: columns) { tileButton($0, compact: small, inLine: !small) }
            }
            if large, !scenes.isEmpty {
                Text("Scenes").font(.system(size: 13, weight: .bold)).foregroundStyle(C.muted)
                WidgetGrid(items: Array(scenes.prefix(6)), columns: 3) { sceneButton($0) }.frame(height: CGFloat(sceneRows) * 41 - 7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func allButton(iconOnly: Bool) -> some View {
        let on = home?.anyLightOn(in: room) ?? false
        return Button(intent: RoomLightsIntent(room, on: !on)) {
            HStack(spacing: 5) {
                Image(systemName: "power")
                if !iconOnly { Text(on ? "All off" : "All on") }
            }
            .font(.system(size: 13, weight: .bold)).foregroundStyle(on ? C.rustLight : C.muted)
            .padding(.horizontal, iconOnly ? 7 : 12).padding(.vertical, 6)
            .background(on ? C.rust.opacity(0.22) : C.tile, in: Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(on ? "All off" : "All on")
    }

    private func tileButton(_ t: Tile, compact: Bool, inLine: Bool) -> some View {
        // a medium widget is too low for two rows with the icon on top
        let layout = inLine ? AnyLayout(HStackLayout(spacing: 7)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
        return Button(intent: TileIntent(t)) {
            layout {
                Image(systemName: t.symbol).font(.system(size: compact ? 14 : 16)).foregroundStyle(t.isOn ? C.rustLight : C.emerald).frame(width: inLine ? 20 : nil, height: 18)
                if !inLine { Spacer(minLength: 0) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.name).font(.system(size: compact ? 11 : 13, weight: .semibold)).foregroundStyle(C.text)
                    if !compact { Text(t.kind == .scene ? "Scene" : t.label()).font(.system(size: 11)).foregroundStyle(t.isOn ? C.rustLight : C.muted) }
                }
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, compact || inLine ? 8 : 10).padding(.vertical, inLine ? 4 : compact ? 6 : 7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(t.isOn ? C.tileOn : C.tile, in: RoundedRectangle(cornerRadius: 13))
            .opacity(t.isAvailable ? 1 : 0.5)
        }
        .buttonStyle(.plain).invalidatableContent().accessibilityLabel("\(t.name), \(t.label())")
    }

    /// Not a button: a tap on it opens the app, where the rest are.
    private func moreCell(_ n: Int) -> some View {
        Text("+\(n) more").font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(C.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(C.tile, in: RoundedRectangle(cornerRadius: 13))
    }

    private func sceneButton(_ s: LightScene) -> some View {
        Button(intent: SceneIntent(room: room, index: s.id)) {
            Text(s.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(C.rustLight)
                .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(C.tileOn, in: RoundedRectangle(cornerRadius: 11))
                .overlay { if s.isActive { RoundedRectangle(cornerRadius: 11).strokeBorder(C.rustLight, lineWidth: 1.5) } }
        }
        .buttonStyle(.plain)
    }

    // MARK: Lock Screen
    private var lit: Int { home?.lights(in: room).filter(\.isOn).count ?? 0 }
    private var summary: String { home == nil ? "\(room): not connected" : lit == 0 ? "\(room): lights off" : "\(room): \(lit) on" }
    private var circular: some View {
        Button(intent: RoomLightsIntent(room, on: lit == 0)) {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: lit > 0 ? "lightbulb.fill" : "lightbulb").font(.system(size: 18))
                    Text(home == nil ? "–" : lit > 0 ? "\(lit)" : "Off").font(.system(size: 13, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain).accessibilityLabel(summary)
    }
    private var rectangular: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(room).font(.headline).lineLimit(1)
                Text(home == nil ? "Not connected" : lit == 0 ? "Lights off" : lit == 1 ? "1 light on" : "\(lit) lights on")
            }
            Spacer()
            Button(intent: RoomLightsIntent(room, on: lit == 0)) { Image(systemName: "power").font(.title3) }.buttonStyle(.plain)
        }
    }
}

/// How a large widget fits a room's tiles into the height it has: the roomiest layout that holds them all.
/// First the icon moves beside the name, then there's an extra column. What still doesn't fit is counted in the last cell.
struct RoomGrid: Equatable {
    var columns: Int
    var inLine: Bool
    var shown: Int
    var hidden: Int

    enum Cell: Identifiable {
        case tile(Tile), more(Int)
        var id: String {
            switch self {
            case .tile(let t): return t.id
            case .more: return "more"
            }
        }
    }

    init(count: Int, columns base: Int, height: CGFloat) {
        func rows(_ inLine: Bool) -> Int { max(1, Int((height + 7) / ((inLine ? 38 : 60) + 7))) }
        for (extra, inLine) in [(0, false), (0, true), (1, false), (1, true)] where count <= (base + extra) * rows(inLine) {
            columns = base + extra; self.inLine = inLine; shown = count; hidden = 0
            return
        }
        columns = base + 1; inLine = true
        shown = columns * rows(true) - 1; hidden = count - shown
    }
    func cells(_ tiles: [Tile]) -> [Cell] { tiles.prefix(shown).map(Cell.tile) + (hidden > 0 ? [.more(hidden)] : []) }
}

/// Rows of equal cells that fill the space, however many there are.
struct WidgetGrid<Item: Identifiable, Cell: View>: View {
    var items: [Item]
    var columns: Int
    @ViewBuilder var cell: (Item) -> Cell

    var body: some View {
        VStack(spacing: 7) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(spacing: 7) {
                    ForEach(items[start..<min(start + columns, items.count)]) { cell($0) }
                    ForEach(0..<max(0, start + columns - items.count), id: \.self) { _ in Color.clear }
                }
            }
        }
    }
}

struct WidgetNotice: View {
    var title: String
    var message: String
    var symbol = "wifi.slash"
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(C.emerald).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.title2).foregroundStyle(C.muted)
            Text(message).font(.system(size: 13, weight: .semibold)).foregroundStyle(C.text).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
