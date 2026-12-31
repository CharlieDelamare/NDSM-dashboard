import SwiftUI

/// The floor plan, over the whole screen. Tap a room or a device to switch it, press and hold for more,
/// Arrange to move things. The layout is the dashboard's, so a change here shows there too.
struct PlanView: View {
    @Environment(Store.self) private var store
    @State private var draft: FloorPlan? // while arranging
    @State private var drag: (entity: String, at: CGPoint)?
    @State private var map = CGRect.zero // where the plan is, in "plan" coordinates
    @State private var frame: PlanFrame?
    @State private var picking: Picked?
    @State private var isSaving = false
    @State private var holds = 0

    private struct Picked: Identifiable { var id: Int }

    var body: some View {
        VStack(spacing: 14) {
            header
            if let plan = draft ?? store.plan {
                GeometryReader { g in area(plan, PlanFrame(plan: plan.size, area: g.size), g) }
                if draft != nil { tray(plan) }
            }
        }
        .padding(.horizontal, store.isWide ? 20 : 12).padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if let drag, let t = devices.first(where: { $0.entity == drag.entity }) {
                PlanDot(tile: t, isSmall: false, isEditing: true).position(drag.at).allowsHitTesting(false)
            }
        }
        .coordinateSpace(.named("plan"))
        .background(C.bg.ignoresSafeArea())
        .sensoryFeedback(.impact(weight: .medium), trigger: holds)
        .sheet(item: $picking) { p in
            picker(p.id).environment(store).foregroundStyle(C.text).preferredColorScheme(.dark).presentationBackground(C.panel)
                .presentationDetents([.medium, .large])
        }
        .task {
            await store.loadPlan() // it may have been arranged elsewhere
            #if DEBUG
            if UserDefaults.standard.string(forKey: "screen") == "plan-edit" { draft = store.plan }
            #endif
        }
        .onChange(of: draft == nil) { _, isDone in store.isArranging = !isDone }
        .onDisappear { store.isArranging = false }
    }

    private var devices: [Tile] { FloorPlan.devices(store.home) }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Floor plan").font(.serif(24))
                Text(draft == nil ? "Tap a room or a light. Press and hold for more." : "Drag things into place. Tap a room to change which one it is.")
                    .font(.footnote).foregroundStyle(C.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if draft == nil {
                Chip("Arrange", symbol: "pencil", isOn: false) { Task { await store.loadPlan(); draft = store.plan } }.fixedSize()
                RoundButton(symbol: "xmark", label: "Close") { store.showsPlan = false }
            } else {
                Chip("Cancel", isOn: false) { draft = nil }.fixedSize()
                Chip(isSaving ? "Saving…" : "Save", isOn: true) { save() }.fixedSize()
            }
        }
        .disabled(isSaving)
    }
    private func save() {
        guard let plan = draft else { return }
        isSaving = true
        Task {
            if await store.savePlan(plan) { draft = nil }
            isSaving = false
        }
    }

    // MARK: the plan

    private func area(_ plan: FloorPlan, _ f: PlanFrame, _ g: GeometryProxy) -> some View {
        let origin = g.frame(in: .named("plan")).origin
        let place = CGRect(x: origin.x + (g.size.width - f.size.width) / 2, y: origin.y + (g.size.height - f.size.height) / 2, width: f.size.width, height: f.size.height)
        let devices = devices, at = plan.places(devices, turned: f.turned, scale: f.scale).at, isSmall = f.scale < 0.5
        return ZStack(alignment: .topLeading) {
            ForEach(Array(plan.rooms.enumerated()), id: \.offset) { i, r in
                PlanRoom(shape: f.path(r.points), fill: r.isOutside ? .clear : C.panel, name: r.name, isOn: lights(r).contains(where: \.isOn),
                         isTappable: draft != nil || !lights(r).isEmpty) { tapRoom(i, r) } hold: { holdRoom(r) }
            }
            Canvas { ctx, _ in draw(plan, f, devices.filter { $0.isLight && $0.isOn }, at, in: &ctx) }.allowsHitTesting(false)
            ForEach(Array(plan.rooms.enumerated()), id: \.offset) { _, r in name(r, isSmall: isSmall).position(f.point(r.centre)).allowsHitTesting(false) }
            ForEach(devices) { t in
                if let p = at[t.entity] { dot(t, isSmall: isSmall).position(f.point(p)) }
            }
        }
        .frame(width: f.size.width, height: f.size.height)
        .position(x: g.size.width / 2, y: g.size.height / 2)
        .onChange(of: place, initial: true) { map = place }
        .onChange(of: f, initial: true) { frame = f }
    }

    private func draw(_ plan: FloorPlan, _ f: PlanFrame, _ lamps: [Tile], _ at: [String: CGPoint], in ctx: inout GraphicsContext) {
        let line = C.text
        for x in plan.fixtures {
            let p = f.path([CGPoint(x: x[0], y: x[1]), CGPoint(x: x[0] + x[2], y: x[1]), CGPoint(x: x[0] + x[2], y: x[1] + x[3]), CGPoint(x: x[0], y: x[1] + x[3])])
            ctx.fill(p, with: .color(line.opacity(0.05)))
            ctx.stroke(p, with: .color(line.opacity(0.14)), lineWidth: 2 * f.scale)
        }
        // a lit lamp glows in its own colour, inside its room
        for t in lamps {
            guard let p = at[t.entity], let room = plan.rooms.first(where: { $0.contains(p) }) else { continue }
            let strength = 0.3 + 0.5 * Double(t.brightness ?? 100) / 100
            ctx.fill(f.path(room.points), with: .radialGradient(Gradient(colors: [t.glow.opacity(strength), t.glow.opacity(0.04)]),
                                                                center: f.point(p), startRadius: 0, endRadius: 330 * f.scale))
        }
        for r in plan.rooms {
            ctx.stroke(f.path(r.points), with: .color(Color(hex: 0x4B5A51)), style: r.isOutside
                ? StrokeStyle(lineWidth: 4 * f.scale, lineJoin: .round, dash: [14 * f.scale, 10 * f.scale]) : StrokeStyle(lineWidth: 10 * f.scale, lineJoin: .round))
        }
        for l in plan.doors { ctx.stroke(f.line(l), with: .color(C.panel), lineWidth: 11 * f.scale) }
        for l in plan.windows { ctx.stroke(f.line(l), with: .color(C.blue), style: StrokeStyle(lineWidth: max(2, 5 * f.scale), lineCap: .round)) }
    }

    private func name(_ r: FloorPlan.Room, isSmall: Bool) -> some View {
        let on = lights(r).filter(\.isOn).count
        return VStack(spacing: 0) {
            Text(r.name).font(.serif(isSmall ? 12 : 18))
            if on > 0, !r.name.isEmpty { Text("\(on) on").font(.system(size: isSmall ? 10 : 12, weight: .semibold)) }
        }
        .multilineTextAlignment(.center).shadow(color: C.bg, radius: 3).fixedSize()
    }

    private func lights(_ r: FloorPlan.Room) -> [Tile] {
        guard let room = r.room else { return [] }
        return store.home?.lights(in: room).filter(\.isAvailable) ?? []
    }
    private func tapRoom(_ i: Int, _ r: FloorPlan.Room) {
        if draft != nil { picking = Picked(id: i); return }
        guard let room = r.room else { return }
        store.setRoom(room, on: !lights(r).contains(where: \.isOn))
    }
    private func holdRoom(_ r: FloorPlan.Room) {
        guard draft == nil, let room = r.room, !lights(r).isEmpty else { return }
        holds += 1
        store.sheet = .scenes(room)
    }

    // MARK: devices

    @ViewBuilder private func dot(_ t: Tile, isSmall: Bool) -> some View {
        let v = PlanDot(tile: t, isSmall: isSmall, isEditing: draft != nil)
        if draft != nil {
            v.opacity(drag?.entity == t.entity ? 0.01 : 1).gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named("plan"))
                    .onChanged { drag = (t.entity, $0.location) }
                    .onEnded { drop(t, at: $0.location) })
        } else {
            v.onTapGesture { tap(t) }
                .onLongPressGesture(minimumDuration: 0.4) { hold(t) }
                .sensoryFeedback(.selection, trigger: t.isOn)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { tap(t) }
                .accessibilityAction(named: "More") { hold(t) }
        }
    }
    private func tap(_ t: Tile) {
        guard t.isAvailable else { return store.say("\(t.name) is unavailable") }
        switch t.kind {
        case .appliance:
            if t.hasDetails { hold(t) } else {
                let a = Appliance(t)
                store.say("\(t.name): \(a.end.map { Fmt.minutesLeft(until: $0) } ?? a.label)")
            }
        case .media where !t.isOn: store.say("\(t.name) is off")
        case .lock:
            store.tap(t)
            if store.armedLock == t.id { store.say("Tap again to unlock") }
        default: store.tap(t)
        }
    }
    private func hold(_ t: Tile) {
        guard t.isAvailable, t.hasDetails else { return }
        holds += 1
        store.sheet = .tile(t.id)
    }
    private func drop(_ t: Tile, at p: CGPoint) {
        drag = nil
        guard var plan = draft, let f = frame else { return }
        plan.move(t.entity, to: map.contains(p) ? plan.clamp(f.plan(from: CGPoint(x: p.x - map.minX, y: p.y - map.minY))) : nil)
        draft = plan
    }

    private func tray(_ plan: FloorPlan) -> some View {
        let rest = plan.places(devices, turned: false, scale: 1).rest
        return VStack(alignment: .leading, spacing: 12) {
            Text(rest.isEmpty ? "Drag something here to take it off the plan" : "Not on the plan:").font(.footnote.weight(.semibold)).foregroundStyle(C.muted)
            if !rest.isEmpty {
                Flow(spacing: 22) { ForEach(rest) { dot($0, isSmall: false).padding(.bottom, 16) } }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(C.panel, in: RoundedRectangle(cornerRadius: 24))
    }

    // MARK: which room is this?

    private func picker(_ i: Int) -> some View {
        let shape = draft.flatMap { $0.rooms.indices.contains(i) ? $0.rooms[i] : nil }
        let rooms = (store.home?.rooms ?? []).filter { $0 != "Other" }
        return Window(shape.map { $0.name.isEmpty ? "Room" : $0.name } ?? "Room", subtitle: "Which room is this?") {
            Flow {
                ForEach(rooms, id: \.self) { r in Chip(r, isOn: r == shape?.room) { draft?.assign(i, to: r); picking = nil } }
                Chip("None of these", isOn: shape?.room == nil) { draft?.assign(i, to: nil); picking = nil }
            }
        }
    }
}

private struct PlanRoom: View {
    var shape: Path, fill: Color, name: String, isOn: Bool, isTappable: Bool
    var tap: () -> Void
    var hold: () -> Void
    @State private var isPressed = false

    var body: some View {
        shape.fill(isPressed ? C.tile : fill)
            .contentShape(shape)
            .onTapGesture(perform: tap)
            .onLongPressGesture(minimumDuration: 0.4, perform: hold) { isPressed = $0 }
            .allowsHitTesting(isTappable)
            .sensoryFeedback(.selection, trigger: isOn)
            .accessibilityElement().accessibilityLabel("\(name), \(isOn ? "lights on" : "lights off")").accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }.accessibilityAction(named: "Scenes") { hold() }
            .accessibilityHidden(!isTappable)
    }
}

struct PlanDot: View {
    var tile: Tile, isSmall: Bool, isEditing: Bool

    var body: some View {
        let lit = tile.isLit, isLamp = tile.isLight && lit, d: CGFloat = isSmall ? 32 : 46
        Image(systemName: tile.symbol).font(.system(size: isSmall ? 15 : 20))
            .foregroundStyle(isLamp ? Color(hex: 0x2A1C10) : lit ? C.rustLight : C.muted)
            .frame(width: d, height: d)
            .background(isLamp ? tile.glow : lit ? Color(hex: 0x4A3527) : C.tile, in: Circle())
            .overlay {
                if isEditing { Circle().strokeBorder(C.ochre, style: StrokeStyle(lineWidth: 2, dash: [5, 4])) }
                else if !isLamp { Circle().strokeBorder(C.text.opacity(0.16)) }
            }
            .shadow(color: isLamp ? tile.glow.opacity(0.8) : .clear, radius: 9)
            .overlay(alignment: .bottom) {
                if !isSmall {
                    Text(tile.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(C.text).shadow(color: C.bg, radius: 2).shadow(color: C.bg, radius: 2)
                        .fixedSize().frame(height: 0, alignment: .top).offset(y: 2)
                }
            }
            .opacity(tile.isAvailable ? 1 : 0.4)
            .contentShape(Circle().inset(by: isSmall ? -5 : 0))
            .accessibilityElement().accessibilityLabel("\(tile.name), \(tile.room), \(tile.label())")
    }
}
