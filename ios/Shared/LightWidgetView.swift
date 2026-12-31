import AppIntents
import SwiftUI
import WidgetKit

/// One light: its Hue scenes, then its built-in effects, as many as fit, and on or off.
struct LightWidgetView: View {
    var name: String
    var tile: Tile?
    var message: String?
    var family: WidgetFamily

    private var small: Bool { family == .systemSmall }
    private var columns: Int { small ? 2 : 3 }
    private var rows: Int { family == .systemLarge ? 6 : 2 }

    var body: some View {
        if let t = tile {
            VStack(alignment: .leading, spacing: 8) {
                header(t)
                if t.looks.isEmpty {
                    Text("This light has no scenes or effects").font(.footnote).foregroundStyle(C.muted)
                } else {
                    WidgetGrid(items: Array(t.looks.prefix(columns * rows)), columns: columns) { button(t, $0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if let message {
            WidgetNotice(title: name, message: message)
        } else {
            WidgetNotice(title: name, message: "Press and hold, then Edit Widget, to pick a light", symbol: "lightbulb")
        }
    }

    private func header(_ t: Tile) -> some View {
        HStack(spacing: 6) {
            Text(t.name).font(.system(size: small ? 13 : 16, weight: .bold)).foregroundStyle(C.emerald).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if !small { Text(t.label()).font(.system(size: 12)).foregroundStyle(C.muted).lineLimit(1) }
            Button(intent: TileIntent(t)) {
                Image(systemName: "power").font(.system(size: 13, weight: .bold)).foregroundStyle(t.isOn ? C.rustLight : C.muted)
                    .padding(.horizontal, small ? 7 : 12).padding(.vertical, 6)
                    .background(t.isOn ? C.rust.opacity(0.22) : C.tile, in: Capsule())
            }
            .buttonStyle(.plain).accessibilityLabel(t.isOn ? "Turn off" : "Turn on")
        }
    }

    private func button(_ t: Tile, _ l: Look) -> some View {
        Button(intent: LookIntent(t, l)) {
            Text(l.name).font(.system(size: small ? 12 : 13, weight: .semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75)
                .foregroundStyle(l.isScene ? C.rustLight : C.text)
                .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(l.isScene ? C.tileOn : C.tile, in: RoundedRectangle(cornerRadius: 13))
                .overlay { if l.isActive { RoundedRectangle(cornerRadius: 13).strokeBorder(C.rustLight, lineWidth: 1.5) } }
                .opacity(t.isAvailable ? 1 : 0.5)
        }
        .buttonStyle(.plain).invalidatableContent()
    }
}
