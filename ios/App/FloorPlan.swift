import SwiftUI

/// The home from above, as the dashboard keeps it: rooms as shapes in centimetres, and where each device sits.
struct FloorPlan: Equatable {
    struct Room: Equatable {
        var name: String
        /// Which of the dashboard's rooms it is, if any.
        var room: String?
        var label: CGPoint?
        var isOutside: Bool
        var points: [CGPoint]

        var box: CGRect {
            let x = points.map(\.x), y = points.map(\.y)
            return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
        }
        var centre: CGPoint { label ?? CGPoint(x: box.midX, y: box.midY) }

        func contains(_ p: CGPoint) -> Bool {
            var inside = false, j = points.count - 1
            for i in points.indices {
                let a = points[i], b = points[j]
                if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
                j = i
            }
            return inside
        }
    }

    var size: CGSize
    var rooms: [Room]
    var windows: [[Double]], doors: [[Double]], fixtures: [[Double]]
    var items: [String: CGPoint] = [:]
    /// Taken off the plan by hand, so they aren't put back in their room by themselves.
    var removed: Set<String> = []

    init?(_ j: JSON) {
        func numbers(_ v: JSON) -> [Double] { v.list.compactMap(\.number) }
        func point(_ v: JSON) -> CGPoint? { let n = numbers(v); return n.count == 2 ? CGPoint(x: n[0], y: n[1]) : nil }
        func fours(_ v: JSON) -> [[Double]] { v.list.map(numbers).filter { $0.count == 4 } }
        guard let s = point(j["size"]), s.x > 0, s.y > 0 else { return nil }
        size = CGSize(width: s.x, height: s.y)
        rooms = j["rooms"].list.compactMap { r in
            let p = r["points"].list.compactMap(point)
            return p.count < 3 ? nil : Room(name: r["name"].string ?? "", room: r["room"].string, label: point(r["label"]), isOutside: r["outside"].bool == true, points: p)
        }
        guard !rooms.isEmpty else { return nil }
        windows = fours(j["windows"]); doors = fours(j["doors"]); fixtures = fours(j["fixtures"])
        for (e, v) in j["items"].dict { if let p = point(v) { items[e] = p } else { removed.insert(e) } }
    }

    var json: JSON {
        func numbers(_ v: [Double]) -> JSON { .array(v.map(JSON.number)) }
        func point(_ p: CGPoint) -> JSON { numbers([p.x, p.y]) }
        var places: [String: JSON] = items.mapValues(point)
        for e in removed { places[e] = JSON.null }
        return [
            "size": numbers([size.width, size.height]),
            "rooms": .array(rooms.map { r in
                var o: [String: JSON] = ["name": .string(r.name), "points": .array(r.points.map(point))]
                if let room = r.room { o["room"] = .string(room) }
                if let l = r.label { o["label"] = point(l) }
                if r.isOutside { o["outside"] = .bool(true) }
                return .object(o)
            }),
            "windows": .array(windows.map(numbers)), "doors": .array(doors.map(numbers)), "fixtures": .array(fixtures.map(numbers)),
            "items": .object(places),
        ]
    }

    // MARK: devices

    /// What the plan shows: everything on Home you can switch or watch, one per entity.
    static func devices(_ home: Home?) -> [Tile] {
        var seen = Set<String>()
        return (home?.tiles ?? []).filter { ![.scene, .climate, .sensor].contains($0.kind) && seen.insert($0.entity).inserted }
    }

    /// Each device's saved place, else a spot in rows under its room's name. The rest are left over.
    func places(_ devices: [Tile], turned: Bool, scale: CGFloat) -> (at: [String: CGPoint], rest: [Tile]) {
        let step = max(75, (scale < 0.5 ? 42 : 66) / scale) // far enough apart to tap, and for the names on a bigger plan
        var at: [String: CGPoint] = [:], rest: [Tile] = [], waiting: [Int: [Tile]] = [:]
        for d in devices {
            if let p = items[d.entity] { at[d.entity] = p }
            else if !removed.contains(d.entity), let i = rooms.firstIndex(where: { $0.room == d.room }) { waiting[i, default: []].append(d) }
            else { rest.append(d) }
        }
        for (i, list) in waiting {
            let c = rooms[i].centre
            for (n, d) in list.enumerated() {
                let inRow = min(3, list.count - n / 3 * 3)
                let right = (CGFloat(n % 3) - CGFloat(inRow - 1) / 2) * step, down = CGFloat(1 + n / 3) * step
                at[d.entity] = clamp(CGPoint(x: c.x + (turned ? down : right), y: c.y + (turned ? -right : down)))
            }
        }
        return (at, rest)
    }
    func clamp(_ p: CGPoint) -> CGPoint { CGPoint(x: min(size.width, max(0, p.x)), y: min(size.height, max(0, p.y))) }

    /// A place on the plan, or nil to take it off.
    mutating func move(_ entity: String, to p: CGPoint?) {
        items[entity] = p.map { CGPoint(x: $0.x.rounded(), y: $0.y.rounded()) }
        if p == nil { removed.insert(entity) } else { removed.remove(entity) }
    }

    /// Says which room a shape is. One that's in use elsewhere swaps places, devices and all.
    mutating func assign(_ i: Int, to want: String?) {
        guard rooms.indices.contains(i), want != rooms[i].room else { return }
        guard let want else { rooms[i].room = nil; return }
        guard let k = rooms.firstIndex(where: { $0.room == want }) else { rooms[i].room = want; rooms[i].name = want; return }
        let a = rooms[i], b = rooms[k]
        items = items.mapValues { (p: CGPoint) -> CGPoint in
            for (from, to) in [(a, b), (b, a)] where from.contains(p) {
                let f = from.box, t = to.box
                return CGPoint(x: (t.minX + (p.x - f.minX) / f.width * t.width).rounded(), y: (t.minY + (p.y - f.minY) / f.height * t.height).rounded())
            }
            return p
        }
        rooms[i].name = b.name; rooms[k].name = a.name
        rooms[i].room = b.room; rooms[k].room = a.room
    }
}

/// From centimetres to the screen. On an upright screen the plan is turned a quarter, so it fills it.
struct PlanFrame: Equatable {
    var turned: Bool
    var scale: CGFloat
    var plan: CGSize
    var size: CGSize { CGSize(width: (turned ? plan.height : plan.width) * scale, height: (turned ? plan.width : plan.height) * scale) }

    init(plan: CGSize, area: CGSize) {
        self.plan = plan
        turned = area.height > area.width
        let w = turned ? plan.height : plan.width, h = turned ? plan.width : plan.height
        scale = max(0.01, min((area.width - 12) / w, (area.height - 12) / h))
    }
    func point(_ p: CGPoint) -> CGPoint {
        turned ? CGPoint(x: (plan.height - p.y) * scale, y: p.x * scale) : CGPoint(x: p.x * scale, y: p.y * scale)
    }
    func plan(from s: CGPoint) -> CGPoint {
        turned ? CGPoint(x: s.y / scale, y: plan.height - s.x / scale) : CGPoint(x: s.x / scale, y: s.y / scale)
    }
    func path(_ points: [CGPoint]) -> Path {
        var p = Path()
        p.addLines(points.map(point))
        p.closeSubpath()
        return p
    }
    func line(_ l: [Double]) -> Path {
        var p = Path()
        p.move(to: point(CGPoint(x: l[0], y: l[1])))
        p.addLine(to: point(CGPoint(x: l[2], y: l[3])))
        return p
    }
}

extension Tile {
    /// Lit up on the plan: on, open or busy.
    var isLit: Bool { kind == .appliance ? isAvailable && Appliance(self).isRunning : isOn }
    /// The colour a lamp gives: its own, or its white from candle to daylight.
    var glow: Color {
        if let c = hs { return Color(hue: c.h / 360, saturation: c.s / 100, brightness: 1) }
        let w = kelvin.map { min(1, max(0, ($0 - 2000) / 4500)) } ?? 0.15
        return Color(.sRGB, red: 1, green: (172 + 72 * w) / 255, blue: (92 + 146 * w) / 255)
    }
}
