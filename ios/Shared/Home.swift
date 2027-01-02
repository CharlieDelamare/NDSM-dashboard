import Foundation

/// A Hue scene ("scene.…") or a built-in effect ("prism") of one light.
struct Look: Identifiable, Equatable {
    var id: String, name: String, isActive: Bool
    var isScene: Bool { id.hasPrefix("scene.") }
}

/// One thing on the Home screen: a light, blind, scene, washer…
struct Tile: Identifiable, Equatable {
    enum Kind: Equatable { case toggle, scene, climate, cover, lock, sensor, media, appliance, purifier, other }

    var j: JSON
    // the same entity can be on its own tile and lead a group's
    var id: String { entity + "|" + name + "|" + room }
    var entity: String { j["entity"].string ?? "" }
    var domain: String { entity.split(separator: ".").first.map(String.init) ?? "" }
    var name: String { j["name"].text ?? entity }
    var room: String { j["room"].string ?? "Other" }
    var state: String { get { j["state"].text ?? "unavailable" } set { j["state"] = .string(newValue) } }
    var attributes: JSON { get { j["attributes"] } set { j["attributes"] = newValue } }

    var kind: Kind {
        switch j["kind"].string ?? domain {
        case "appliance": return .appliance
        case "purifier": return .purifier
        case "light", "switch", "fan", "input_boolean", "toggle": return .toggle
        case "scene", "script": return .scene
        case "climate": return .climate
        case "cover": return .cover
        case "lock": return .lock
        case "sensor": return .sensor
        case "media_player": return .media
        default: return .other
        }
    }
    var symbol: String {
        Symbols.named(j["icon"].string, else: kind == .appliance ? "washer" : Symbols.domain(domain))
    }
    var isLight: Bool { domain == "light" }
    var isAvailable: Bool { state != "unavailable" }
    var isWide: Bool { [.climate, .appliance, .purifier].contains(kind) }
    var isOn: Bool {
        switch kind {
        case .toggle, .purifier: return state == "on"
        case .cover: return state == "open" || state == "opening"
        case .lock: return state == "unlocked"
        case .media: return !["off", "standby", "unavailable"].contains(state)
        default: return false
        }
    }

    // MARK: lights
    var brightness: Int? { attributes["brightness"].number.map { max(1, Int(($0 / 2.55).rounded())) } }
    private var modes: [String] { attributes["supported_color_modes"].strings }
    var canDim: Bool { isLight && modes.contains { $0 != "onoff" } }
    var canWhite: Bool { isLight && modes.contains("color_temp") }
    var canColour: Bool { isLight && modes.contains { ["hs", "xy", "rgb", "rgbw", "rgbww"].contains($0) } }
    var kelvin: Double? { attributes["color_mode"].string == "color_temp" ? attributes["color_temp_kelvin"].number : nil }
    var hs: (h: Double, s: Double)? {
        guard attributes["color_mode"].string != "color_temp" else { return nil }
        let v = attributes["hs_color"].list.compactMap(\.number)
        return v.count == 2 ? (v[0], v[1]) : nil
    }
    var effects: [String] { attributes["effect_list"].strings.filter { !["off", "None", ""].contains($0) } }
    /// What the light can be set to with one tap: its scenes from the Hue app, then its built-in effects.
    /// Sunrise and sunset are left out: they're slow timers, not a look.
    var looks: [Look] {
        guard isLight else { return [] }
        let picked = j["pendingLook"].string, now = attributes["effect"].string
        func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces).lowercased() }
        let scenes = j["scenes"].list.compactMap { s -> Look? in
            guard let id = s["id"].string else { return nil }
            let name = s["name"].text ?? id
            // a scene named after the effect it runs ("Enchant") is on while that effect is
            return Look(id: id, name: name, isActive: isOn && (picked == id || (picked == nil && now.map(key) == key(name))))
        }
        // such a scene takes the effect's place, so there aren't two buttons with one name
        let taken = Set(scenes.map { key($0.name) }).union(["sunrise", "sunset"])
        return scenes + effects.filter { !taken.contains(key($0)) }.map { Look(id: $0, name: Fmt.sentence($0), isActive: isOn && (picked ?? now) == $0) }
    }

    // MARK: blinds
    struct Blind: Identifiable, Equatable { var id: String; var name: String; var position: Double; var isOpen: Bool }
    private static func position(_ p: JSON, _ state: String?) -> Double { p.number ?? (state == "closed" ? 0 : 100) }
    var position: Double { Self.position(attributes["current_position"], state) }
    var canPosition: Bool {
        kind == .cover && (!attributes["current_position"].isNull || Int(attributes["supported_features"].number ?? 0) & 4 != 0)
    }
    /// A group's blinds, their names without the words they all share ("Left", "Right").
    var blinds: [Blind] {
        let parts = j["parts"].list
        let names = Self.shortNames(parts.map { $0["name"].text ?? "" })
        return zip(parts, names).map { p, n in
            Blind(id: p["entity"].string ?? n, name: n, position: Self.position(p["position"], p["state"].string), isOpen: p["state"].string == "open")
        }
    }
    static func shortNames(_ names: [String]) -> [String] {
        guard names.count > 1 else { return names }
        let words = names.map { $0.split(separator: " ").map(String.init) }
        var i = 0
        while words.allSatisfy({ $0.count > i + 1 && $0[i].lowercased() == words[0][i].lowercased() }) { i += 1 }
        return words.map { Fmt.sentence($0.dropFirst(i).joined(separator: " ")) }
    }

    /// Whether press and hold opens anything.
    var hasDetails: Bool {
        switch kind {
        case .toggle: return canDim
        case .cover: return canPosition
        case .purifier: return true
        case .appliance: return !j["printer"].isNull
        case .media: return isOn
        default: return false
        }
    }

    /// The line under the name.
    func label(sourceLabels: JSON = nil) -> String {
        guard isAvailable else { return "Unavailable" }
        var s: String
        switch kind {
        case .toggle: s = isOn ? "On" + (brightness.map { " · \($0)%" } ?? "") : "Off"
        case .scene: return "Tap to run"
        case .cover:
            s = Fmt.sentence(state)
            if state == "open", j["parts"].list.isEmpty, let p = attributes["current_position"].number, p > 0, p < 100 { s += " · \(Int(p))%" }
        case .sensor: return state + (attributes["unit_of_measurement"].text ?? j["unit"].text ?? "")
        case .media:
            let source = attributes["source"].string.map { " · " + Self.source($0, sourceLabels) } ?? ""
            return !isOn ? "Off" : (state == "playing" ? "Playing" : state == "paused" ? "Paused" : "On") + source
        case .climate:
            return (attributes["current_temperature"].text.map { "now \($0)° · " } ?? "") + state
        case .purifier: return purifierLabel
        default: s = Fmt.sentence(state)
        }
        if state == "on" || state == "open", let on = j["count"]["on"].number, let live = j["count"]["live"].number, on < live {
            s += " · \(Int(on)) of \(Int(live))"
        }
        return s
    }
    static func source(_ s: String, _ labels: JSON) -> String {
        labels.dict.first { $0.key.lowercased() == s.lowercased() }?.value.text ?? Fmt.sentence(s)
    }

    // MARK: purifier
    var problem: (title: String, sub: String)? { j["problem"]["title"].text.map { ($0, j["problem"]["sub"].text ?? "") } }
    var pm25: (value: Double, unit: String)? {
        let r = j["readings"]["pm25"]
        return r["state"].number.map { ($0, r["unit"].text ?? "µg/m³") }
    }
    /// Philips' allergen index: 1-3 good, 4-6 fair, 7-9 poor, 10-12 very poor
    var allergen: (value: Double, word: String)? {
        j["readings"]["allergen"]["state"].number.map { n in (n, n <= 3 ? "good" : n <= 6 ? "fair" : n <= 9 ? "poor" : "very poor") }
    }
    var presets: [String] { attributes["preset_modes"].strings }
    var purifierMode: String {
        !isAvailable ? "Unavailable" : state != "on" ? "Off" : attributes["preset_mode"].text.map(Fmt.sentence) ?? "On"
    }
    private var purifierLabel: String {
        [problem?.title, purifierMode, pm25.map { "PM2.5 \(JSON.number($0.value).text ?? "") \($0.unit)" },
         allergen.map { "Allergen \(Int($0.value)) · \($0.word)" }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// What a washer or 3D printer is doing.
struct Appliance: Equatable {
    var label = "", isIdle = false, isRunning = false, isDone = false, hasFailed = false
    /// Which finish this is, so clearing one doesn't hide the next.
    var finish: String?
    var end: Date?, total: TimeInterval?, fraction: Double?
    /// The end is a real finish time, not "about 12 minutes": it can count down by the second.
    var isExact = false
    var warning: String?, warningDetail: String?

    enum Control: Equatable { case start, readyBy, pause, resume, cancel }
    var controls: [Control] = []
    var maxDelay = 19

    init(_ t: Tile, now: Date = Date()) {
        let j = t.j, state = t.state
        let idles = j["idleStates"].isNull ? ["power_off", "off"] : j["idleStates"].strings
        let dones = j["doneStates"].isNull ? ["end"] : j["doneStates"].strings
        isIdle = idles.contains(state)
        hasFailed = j["failStates"].strings.contains(state)
        let finishedAt = Fmt.date(j["finished"]["at"].string)
        if dones.contains(state) || hasFailed { finish = "end" }
        // a finish shows for an hour, then the tile goes back to idle
        else if isIdle, let at = finishedAt, now.timeIntervalSince(at) < 3600 { finish = j["finished"]["at"].string }
        isDone = finish != nil

        let c = j["controls"], remote = c["remoteStart"].bool == true
        maxDelay = Int(c["delay"]["max"].number ?? 19)
        if !c.dict.isEmpty {
            if state == "reserved" { controls = [.cancel] }
            else if state == "pause" { controls = remote ? [.resume] : [] }
            else if !isIdle && !isDone { controls = remote ? [.pause] : [] }
            else if remote { controls = [.start, .readyBy] }
        }

        if isDone {
            label = (hasFailed ? "Failed" : "Finished") + (finish != "end" ? finishedAt.map { " at " + Fmt.time($0) } ?? "" : "")
        } else if state == "reserved" {
            label = "Starts later" + (Fmt.date(c["readyAt"].string).map { " · ready " + Fmt.time($0) } ?? "")
        } else if isIdle {
            let awake = !["power_off", "off", "unavailable"].contains(state)
            label = !c.dict.isEmpty && !remote && awake ? "Press Remote Start on the machine to start it from here" : "Off"
        } else {
            isRunning = true
            label = j["stateLabels"][state].text ?? Fmt.sentence(state)
            fraction = j["progress"].number.map { min(1, max(0, $0 / 100)) }
            if let f = fraction { label += " · \(Int((f * 100).rounded()))%" }
            let layers = j["layers"].list.compactMap(\.number)
            if layers.count == 2, layers[1] > 0 { label += " · layer \(Int(layers[0])) of \(Int(layers[1]))" }
            let raw = j["remaining"]["state"].text
            if let d = Fmt.date(raw) { end = d; isExact = true }
            else if let m = Self.minutes(j["remaining"]) { end = now.addingTimeInterval(m * 60) }
            total = Self.minutes(j["total"]).map { $0 * 60 }
            if fraction == nil, let end, let total, total > 0 { fraction = min(1, max(0, 1 - end.timeIntervalSince(now) / total)) }
        }

        let p = j["printer"]
        if !p.isNull, t.isAvailable {
            if let e = p["errors"].strings.first { warning = "Needs attention"; warningDetail = e }
            else if !p["low"].isNull {
                warning = "\(p["low"]["type"].text ?? "Filament") running low"
                let slot = p["low"]["slot"].text.flatMap { $0 == "External" ? nil : " in slot \($0)" } ?? ""
                warningDetail = "\(p["low"]["remain"].text ?? "?")% left" + slot
            }
        }
    }

    /// Minutes, hours or seconds as a number, or "1:05:00".
    static func minutes(_ r: JSON) -> Double? {
        guard let s = r["state"].text else { return nil }
        if let n = Double(s) { return r["unit"].string == "h" ? n * 60 : r["unit"].string == "s" ? n / 60 : n }
        let parts = s.split(separator: ":").compactMap { Double($0) }
        return parts.count >= 2 && s.contains(":") && !s.contains("T") ? parts[0] * 60 + parts[1] : nil
    }
}

struct LightScene: Identifiable, Equatable {
    var id: Int, name: String, icon: String?, isActive: Bool, targets: JSON
}

/// Everything from /api/home.
struct Home: Equatable {
    var tiles: [Tile], scenes: [String: [LightScene]], rooms: [String], players: [Player]
    var indoor: Double?, indoorRooms: [(name: String, temp: Double)], isDemo: Bool, musicError: String?

    static func == (a: Home, b: Home) -> Bool { a.tiles == b.tiles && a.scenes == b.scenes && a.players == b.players && a.indoor == b.indoor }

    init(_ j: JSON) {
        tiles = j["tiles"].list.map(Tile.init)
        scenes = j["scenes"].dict.mapValues { list in
            list.list.enumerated().map { i, s in
                LightScene(id: i, name: s["name"].text ?? "", icon: s["icon"].string, isActive: s["active"].bool == true, targets: s["targets"])
            }
        }
        var seen: [String] = []
        for t in tiles where !seen.contains(t.room) { seen.append(t.room) }
        let order = j["roomOrder"].strings
        func rank(_ r: String) -> Int { order.firstIndex(of: r) ?? (r == "Other" ? 999 : 500) }
        rooms = seen.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        players = j["music"].list.map(Player.init)
        indoor = j["indoor"]["temp"].number
        indoorRooms = j["indoor"]["rooms"].list.map { ($0["name"].text ?? "", $0["temp"].number ?? 0) }
        isDemo = j["mode"].string != "live"
        musicError = j["musicError"].string
    }

    func tiles(in room: String) -> [Tile] { tiles.filter { $0.room == room } }
    func lights(in room: String) -> [Tile] { tiles.filter { $0.room == room && $0.isLight } }
    /// Lights that can do more than dim, the ones with Hue scenes first.
    var lightsWithLooks: [Tile] {
        let all = tiles.filter { !$0.looks.isEmpty }
        return all.filter { $0.looks[0].isScene } + all.filter { !$0.looks[0].isScene }
    }
    func anyLightOn(in room: String) -> Bool { lights(in: room).contains(where: \.isOn) }
}
