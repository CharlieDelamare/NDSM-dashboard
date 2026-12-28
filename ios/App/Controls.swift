import SwiftUI

struct Panel<V: View>: View {
    @ViewBuilder var content: V
    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(C.panel, in: RoundedRectangle(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(C.edge) }
            .clipShape(RoundedRectangle(cornerRadius: 24))
    }
}

struct SectionTitle: View {
    var text: String
    var detail: String?
    init(_ text: String, detail: String? = nil) { self.text = text; self.detail = detail }
    var body: some View {
        HStack {
            Text(text).font(.footnote.weight(.semibold)).foregroundStyle(C.muted)
            if let detail { Text(detail).font(.footnote.weight(.semibold)).monospacedDigit() }
            Spacer()
        }
    }
}

struct RoundButton: View {
    var symbol: String, label: String, isOn = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(isOn ? C.rustLight : C.emerald)
                .frame(width: 40, height: 40).background(isOn ? C.tileOn : C.tile, in: Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct Chip: View {
    var text: String, symbol: String?, isOn: Bool
    var action: () -> Void
    init(_ text: String, symbol: String? = nil, isOn: Bool, action: @escaping () -> Void) {
        self.text = text; self.symbol = symbol; self.isOn = isOn; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(text).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(isOn ? C.rustLight : C.text)
            .padding(.horizontal, 14).frame(minHeight: 38).background(isOn ? C.tileOn : C.tile, in: Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Chips and buttons that wrap onto as many lines as they need.
struct Flow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? r.width, height: r.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, arrange(bounds.width, subviews).points) {
            v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: min(bounds.width, v.sizeThatFits(.unspecified).width), height: nil))
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            row = max(row, s.height); widest = max(widest, x - spacing)
        }
        return (points, widest, y + row)
    }
}

/// A thick slider you can drag from anywhere on the bar.
struct BarSlider: View {
    var value: Double // 0...1
    var fill: Color = C.ochre
    var gradient: [Color]?
    var label: String
    var onChange: (Double, _ done: Bool) -> Void
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { geo in
            let v = min(1, max(0, dragging ?? value)), w = geo.size.width
            ZStack(alignment: .leading) {
                if let gradient {
                    LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing)
                    Circle().fill(.white).shadow(radius: 3).padding(5).offset(x: v * (w - geo.size.height))
                } else {
                    C.tile
                    Rectangle().fill(fill.opacity(0.85)).frame(width: w * v)
                }
            }
            .clipShape(Capsule()).contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let x = min(1, max(0, g.location.x / w))
                    dragging = x
                    onChange(x, false)
                }
                .onEnded { _ in
                    if let x = dragging { onChange(x, true) }
                    dragging = nil
                })
        }
        .frame(height: 46)
        .accessibilityElement().accessibilityLabel(label).accessibilityValue("\(Int(value * 100))%")
        .accessibilityAdjustableAction { d in onChange(min(1, max(0, value + (d == .increment ? 0.1 : -0.1))), true) }
    }
}

/// Angle is the hue, distance from the middle is how strong the colour is.
struct ColourWheel: View {
    var hue: Double, saturation: Double // 0...360, 0...100
    var onPick: (Double, Double) -> Void
    @State private var dragging: (h: Double, s: Double)?

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height), r = size / 2
            let h = dragging?.h ?? hue, s = dragging?.s ?? saturation, a = h * .pi / 180
            ZStack {
                Circle().fill(AngularGradient(colors: stride(from: 0.0, through: 1, by: 1.0 / 12).map { Color(hue: $0, saturation: 1, brightness: 1) },
                                              center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: r))
                Circle().fill(Color(hue: h / 360, saturation: s / 100, brightness: 1)).overlay { Circle().strokeBorder(.white, lineWidth: 3) }
                    .frame(width: 30, height: 30).shadow(radius: 3)
                    .offset(x: sin(a) * r * s / 100, y: -cos(a) * r * s / 100)
            }
            .frame(width: size, height: size).contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let dx = g.location.x - r, dy = g.location.y - r
                    let angle = (atan2(dx, -dy) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
                    let p = (h: Double(angle.rounded()), s: Double((min(1, hypot(dx, dy) / r) * 100).rounded()))
                    dragging = p
                    onPick(p.h, p.s)
                }
                .onEnded { _ in dragging = nil })
            .frame(maxWidth: .infinity)
        }
        .accessibilityLabel("Colour wheel")
    }
}

struct Progress: View {
    var value: Double, colour = C.rustLight
    var body: some View {
        GeometryReader { g in
            Capsule().fill(C.text.opacity(0.12)).overlay(alignment: .leading) { Capsule().fill(colour).frame(width: g.size.width * min(1, max(0, value))) }
        }
        .frame(height: 5).accessibilityHidden(true)
    }
}

struct Artwork: View {
    var path: String?
    var symbol = "music.note"
    var size: CGFloat
    var body: some View {
        ZStack {
            LinearGradient(colors: [C.tileOn, C.emeraldDeep.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: symbol).font(.system(size: size * 0.3)).foregroundStyle(C.muted)
            if let url = API.url(path) { AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.12))
        .accessibilityHidden(true)
    }
}
