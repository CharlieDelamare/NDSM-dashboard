import AppIntents
import WidgetKit

/// A room, as picked when setting up a widget, a Control Center button or a shortcut.
struct RoomEntity: AppEntity, Hashable {
    var id: String
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Room"
    static let defaultQuery = RoomQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct RoomQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [RoomEntity] { identifiers.map(RoomEntity.init) }
    func entities(matching string: String) async throws -> [RoomEntity] {
        try await suggestedEntities().filter { $0.id.localizedCaseInsensitiveContains(string) }
    }
    func suggestedEntities() async throws -> [RoomEntity] {
        if let home = try? await HomeFeed.load() { return home.rooms.map(RoomEntity.init) }
        return Settings.cached("/api/home", maxAge: .infinity).map { Home($0).rooms.map(RoomEntity.init) } ?? []
    }
    func defaultResult() async -> RoomEntity? { try? await suggestedEntities().first }
}

/// The house for widgets. A tap answers before every light has reported back, so what was just asked
/// for is shown until Home Assistant agrees, for a few seconds at most.
enum HomeFeed {
    static func load() async throws -> Home {
        let j = try await API.get("/api/home")
        Settings.cache(j, for: "/api/home")
        return Home(j)
    }

    static func expect(_ states: [String: String]) {
        var all = pending()
        let until = Date().addingTimeInterval(8).timeIntervalSince1970
        for (entity, state) in states { all[entity] = "\(until) \(state)" }
        Settings.store.set(all, forKey: "expected")
    }
    private static func pending() -> [String: String] {
        let now = Date().timeIntervalSince1970
        return (Settings.store.dictionary(forKey: "expected") as? [String: String] ?? [:])
            .filter { (Double($0.value.split(separator: " ")[0]) ?? 0) > now }
    }
    static func applyExpected(to home: Home) -> Home {
        var h = home
        let want = pending()
        for i in h.tiles.indices {
            if let w = want[h.tiles[i].entity], h.tiles[i].isAvailable { h.tiles[i].state = String(w.split(separator: " ", maxSplits: 1)[1]) }
        }
        return h
    }
}

/// A tap on a widget's tile. `on` is what the tile should become, so tapping twice in a hurry is safe.
struct TileIntent: AppIntent {
    static let title: LocalizedStringResource = "Use a tile"
    static let isDiscoverable = false
    @Parameter(title: "Entity") var entity: String
    @Parameter(title: "On") var on: Bool

    init() {}
    init(_ t: Tile) { entity = t.entity; on = !t.isOn }

    func perform() async throws -> some IntentResult {
        switch entity.split(separator: ".").first {
        case "scene", "script":
            _ = try await API.action(entity, "activate")
        case "cover":
            HomeFeed.expect([entity: on ? "open" : "closed"])
            _ = try await API.action(entity, on ? "open" : "close")
        case "light":
            HomeFeed.expect([entity: on ? "on" : "off"])
            _ = try await API.action(entity, "light", ["on": .bool(on)])
        default:
            HomeFeed.expect([entity: on ? "on" : "off"])
            _ = try await API.action(entity, "toggle")
        }
        return .result()
    }
}

struct SceneIntent: AppIntent {
    static let title: LocalizedStringResource = "Run a scene"
    static let isDiscoverable = false
    @Parameter(title: "Room") var room: String
    @Parameter(title: "Scene") var index: Int

    init() {}
    init(room: String, index: Int) { self.room = room; self.index = index }

    func perform() async throws -> some IntentResult {
        if let h = Settings.cached("/api/home", maxAge: 3600).map(Home.init), let s = h.scenes[room]?.first(where: { $0.id == index }) {
            HomeFeed.expect(s.targets.dict.mapValues { $0["on"].bool == true ? "on" : "off" })
        }
        _ = try await API.action(nil, "scene", ["room": .string(room), "i": .number(Double(index))])
        return .result()
    }
}

/// Every light in a room. Used by widgets, Control Center, Siri and Shortcuts.
struct RoomLightsIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Set a room's lights"
    static let description = IntentDescription("Turns every light in a room on or off.")
    @Parameter(title: "On") var value: Bool
    @Parameter(title: "Room") var room: RoomEntity

    init() {}
    init(_ room: String, on: Bool) { self.room = RoomEntity(id: room); value = on }

    static func set(_ room: String, on: Bool) async throws {
        if let h = Settings.cached("/api/home", maxAge: 3600).map(Home.init) {
            HomeFeed.expect(Dictionary(h.lights(in: room).map { ($0.entity, on ? "on" : "off") }, uniquingKeysWith: { a, _ in a }))
        }
        _ = try await API.action(nil, "room_lights", ["room": .string(room), "on": .bool(on)])
    }
    func perform() async throws -> some IntentResult {
        try await Self.set(room.id, on: value)
        return .result()
    }
}

struct RoomOnIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn on a room's lights"
    @Parameter(title: "Room") var room: RoomEntity
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await RoomLightsIntent.set(room.id, on: true)
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "\(room.id) lights are on")
    }
}

struct RoomOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn off a room's lights"
    @Parameter(title: "Room") var room: RoomEntity
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await RoomLightsIntent.set(room.id, on: false)
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "\(room.id) lights are off")
    }
}

struct NextFerryIntent: AppIntent {
    static let title: LocalizedStringResource = "Next ferry"
    static let description = IntentDescription("Says when the next boats leave NDSM.")
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date(), f = Ferries(try await API.get("/api/ferries"))
        let parts = f.lines(now: now).compactMap { l -> String? in
            guard let b = l.upcoming(now).first else { return nil }
            let m = max(0, Fmt.minutes(until: b.expected, from: now))
            return "\(l.line) to \(l.place) \(m == 0 ? "now" : "in \(m) minutes"), at \(Fmt.time(b.expected))"
        }
        return .result(dialog: "\(parts.isEmpty ? "No boats in the timetable right now" : parts.joined(separator: ". "))")
    }
}

/// The arrows on the ferry widget: boats from NDSM, or boats home.
struct FlipFerriesIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch ferry direction"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult {
        Settings.widgetFerriesHome.toggle()
        return .result()
    }
}
