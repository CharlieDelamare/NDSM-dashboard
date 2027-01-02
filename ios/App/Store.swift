import SwiftUI

enum Sheet: Identifiable, Equatable {
    case tile(String), scenes(String), ferry(line: String, destination: String), week, alerts, guide, share, calendar, browse, inputs(String), visualizer, settings
    var id: String { "\(self)" }
}

/// Everything on screen, kept fresh while the app is open.
@MainActor @Observable
final class Store {
    private(set) var config: JSON = nil
    private(set) var home: Home?
    private(set) var weather: Weather?
    private(set) var ferries: Ferries?      // boats leaving NDSM
    private(set) var ferriesHome: Ferries?  // boats to NDSM
    private(set) var errors: [String: String] = [:]
    private(set) var queues: [String: JSON] = [:]
    private(set) var pendingPlay: PendingPlay?
    private(set) var toast: String?

    var sheet: Sheet?
    var tab: RootView.Tab = .home
    var isWide = false
    var showsGallery = false
    var showsPlan = false
    var isArranging = false
    var isWatching = false // the visualizer fills this screen
    private(set) var plan: FloorPlan?
    var towardsHome = UserDefaults.standard.bool(forKey: "towardsHome") {
        didSet { UserDefaults.standard.set(towardsHome, forKey: "towardsHome"); Task { await loadFerries() } }
    }
    var needsSetup = Settings.addresses.isEmpty

    struct PendingPlay { var item: JSON, players: [String], previousTitle: String?, until: Date }

    // MARK: loading

    private var loops: [Task<Void, Never>] = []

    func start() {
        guard loops.isEmpty, !needsSetup else { return }
        lastTouch = Date()
        UIApplication.shared.isIdleTimerDisabled = isWatching || (UIDevice.current.userInterfaceIdiom == .pad && keepsAwake)
        loops = [
            every(300) { await self.loadConfig() },
            every(10) { await self.loadHome() },
            every(30) { await self.loadFerries() },
            every(300) { await self.loadWeather() },
            every(2) { self.checkIdle() },
        ]
        #if DEBUG
        openForScreenshot()
        #endif
    }
    func stop() {
        loops.forEach { $0.cancel() }
        loops = []
        saverOn = false
    }
    func restart() {
        needsSetup = Settings.addresses.isEmpty
        errors = [:]
        stop(); start()
    }
    private func every(_ seconds: Double, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                await work()
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    }

    private func load(_ name: String, _ work: () async throws -> Void) async {
        do { try await work(); errors[name] = nil }
        catch is CancellationError {}
        catch { errors[name] = error.localizedDescription }
    }
    private func loadConfig() async {
        await load("Settings") { config = try await API.get("/api/config") }
        await loadPlan()
    }
    /// Quietly: a dashboard without a floor plan just has no button for it.
    func loadPlan() async {
        guard !isArranging, let j = try? await API.get("/api/floorplan") else { return }
        plan = FloorPlan(j["plan"])
    }
    func savePlan(_ p: FloorPlan) async -> Bool {
        do {
            plan = FloorPlan(try await API.post("/api/floorplan", p.json)["plan"]) ?? p
            say("Floor plan saved")
            return true
        } catch {
            say("Not saved: \(error.localizedDescription)")
            return false
        }
    }
    private func loadWeather() async { await load("Weather") { weather = Weather(try await API.get("/api/weather")) } }
    private func loadFerries() async {
        await load("Ferries") {
            ferries = Ferries(try await API.get("/api/ferries"))
            if towardsHome { ferriesHome = Ferries(try await API.get("/api/ferries?dir=home")) }
        }
    }
    func loadHome() async {
        guard sending == 0 else { return }
        let started = sent
        await load("Home") {
            let j = try await API.get("/api/home")
            // an answer from before the last tap would briefly undo it on screen
            if started == sent && sending == 0 { receive(j) }
        }
    }
    func reload() async {
        async let a: Void = loadHome()
        async let b: Void = loadFerries()
        async let c: Void = loadWeather()
        _ = await (a, b, c)
    }
    private func reloadSoon(_ seconds: Double...) {
        for s in seconds { Task { try? await Task.sleep(for: .seconds(s)); await loadHome() } }
    }

    // MARK: what was just asked for, shown until Home Assistant agrees

    private struct Wanted { var state: String, attributes: [String: JSON], until: Date }
    private var wanted: [String: Wanted] = [:]
    private var wantedScene: (room: String, id: Int, until: Date)?
    private var wantedVolume: [String: (value: Double, until: Date)] = [:]
    private var raw: Home?
    private var sending = 0
    private var sent = 0
    private static let patience: TimeInterval = 6

    private func receive(_ j: JSON) {
        raw = Home(j)
        show()
        errors["Music"] = raw?.musicError
        noticeOffline()
        startedPlaying()
        loadQueues()
    }

    private func show() {
        guard var h = raw else { return }
        let now = Date()
        for i in h.tiles.indices {
            let t = h.tiles[i]
            guard let w = wanted[t.entity] else { continue }
            if now > w.until || agrees(t, w) { wanted[t.entity] = nil; continue }
            h.tiles[i].state = w.state
            for (k, v) in w.attributes { h.tiles[i].attributes[k] = v }
        }
        if let w = wantedScene, var list = h.scenes[w.room] {
            if now > w.until || list.first(where: { $0.id == w.id })?.isActive == true { wantedScene = nil }
            else {
                for i in list.indices { list[i].isActive = list[i].id == w.id }
                h.scenes[w.room] = list
            }
        }
        for i in h.players.indices {
            guard let w = wantedVolume[h.players[i].entity] else { continue }
            if now > w.until { wantedVolume[h.players[i].entity] = nil } else { h.players[i].j["volume"] = .number(w.value) }
        }
        home = h
    }
    private func agrees(_ t: Tile, _ w: Wanted) -> Bool {
        guard t.state == w.state || (w.state == "open" && t.state == "opening") || (w.state == "closed" && t.state == "closing") else { return false }
        if let b = w.attributes["brightness"]?.number, abs((t.attributes["brightness"].number ?? 0) - b) > 12 { return false }
        if let k = w.attributes["color_temp_kelvin"]?.number, abs((t.attributes["color_temp_kelvin"].number ?? 0) - k) > 150 { return false }
        return true
    }
    private func want(_ entity: String, _ state: String, _ settings: JSON = nil) {
        var a: [String: JSON] = [:]
        if let b = settings["brightness_pct"].number { a["brightness"] = .number((b * 2.55).rounded()) }
        if let k = settings["color_temp_kelvin"].number { a["color_mode"] = "color_temp"; a["color_temp_kelvin"] = .number(k) }
        if !settings["hs_color"].isNull { a["color_mode"] = "hs"; a["hs_color"] = settings["hs_color"] }
        if let p = settings["position"].number { a["current_position"] = .number(p) }
        if let fx = settings["effect"].string { a["effect"] = .string(fx) }
        wanted[entity] = Wanted(state: state, attributes: a, until: Date().addingTimeInterval(Self.patience))
    }

    // MARK: doing things

    func act(_ entity: String?, _ action: String, _ value: JSON = nil) {
        Task { await send(entity, action, value) }
    }
    private func send(_ entity: String?, _ action: String, _ value: JSON = nil) async {
        show()
        sending += 1; sent += 1
        do {
            let j = try await API.action(entity, action, value)
            sending -= 1
            if sending == 0 { receive(j) }
            errors["Home"] = nil
        } catch {
            sending -= 1
            // it didn't happen, so don't pretend it did
            if let entity { wanted[entity] = nil } else { wanted = [:]; wantedScene = nil }
            show()
            say(error.localizedDescription)
        }
        reloadSoon(1.5, 4)
    }

    private(set) var armedLock: String?
    func tap(_ t: Tile) {
        guard t.isAvailable else { return }
        switch t.kind {
        case .toggle where t.isLight: setLight(t.entity, ["on": .bool(!t.isOn)])
        case .toggle, .purifier: want(t.entity, t.isOn ? "off" : "on"); act(t.entity, "toggle")
        case .scene: act(t.entity, "activate"); say("\(t.name) started")
        case .cover: want(t.entity, t.isOn ? "closed" : "open"); act(t.entity, t.isOn ? "close" : "open")
        case .media: if t.isOn { want(t.entity, "off"); act(t.entity, "toggle") } // it can't be switched on from here
        case .lock:
            if t.state != "locked" { act(t.entity, "lock") }
            else if armedLock == t.id { armedLock = nil; act(t.entity, "unlock") }
            else {
                // unlocking takes a second tap within 3 seconds
                armedLock = t.id
                Task { try? await Task.sleep(for: .seconds(3)); if armedLock == t.id { armedLock = nil } }
            }
        case .appliance:
            let a = Appliance(t)
            if let f = a.finish, dismissed[t.entity] != f { dismissed[t.entity] = f }
            else if t.hasDetails { sheet = .tile(t.id) }
        default: break
        }
    }

    /// Finished washes you've already tapped away.
    var dismissed = UserDefaults.standard.dictionary(forKey: "dismissed") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(dismissed, forKey: "dismissed") }
    }
    func isDismissed(_ t: Tile, _ a: Appliance) -> Bool { a.finish != nil && dismissed[t.entity] == a.finish }

    // Sliders send while you drag, one request at a time; the latest values win.
    private var lightQueue: [String: [String: JSON]] = [:]
    private var lightsBusy: Set<String> = []
    func setLight(_ entity: String, _ settings: JSON) {
        want(entity, settings["on"].bool == false ? "off" : "on", settings)
        show()
        var q = lightQueue[entity] ?? [:]
        if !settings["hs_color"].isNull { q["color_temp_kelvin"] = nil }
        if !settings["color_temp_kelvin"].isNull { q["hs_color"] = nil }
        q.merge(settings.dict) { $1 }
        lightQueue[entity] = q
        guard !lightsBusy.contains(entity) else { return }
        lightsBusy.insert(entity)
        Task {
            while let next = lightQueue.removeValue(forKey: entity) { await send(entity, "light", .object(next)) }
            lightsBusy.remove(entity)
        }
    }
    /// The scenes window: the picked lights together.
    func adjust(_ room: String, _ lights: [Tile], _ settings: JSON) {
        for t in lights where t.isAvailable {
            var mine: [String: JSON] = [:]
            if t.canDim { mine["brightness_pct"] = settings["brightness_pct"] }
            if t.canWhite { mine["color_temp_kelvin"] = settings["color_temp_kelvin"] }
            if t.canColour { mine["hs_color"] = settings["hs_color"] }
            mine = mine.filter { !$0.value.isNull }
            if !mine.isEmpty { want(t.entity, "on", .object(mine)) }
        }
        show()
        var q = settings.dict
        q["room"] = .string(room)
        q["entities"] = .array(lights.map { .string($0.entity) })
        adjusting = .object(q)
        guard !adjustBusy else { return }
        adjustBusy = true
        Task {
            while let next = adjusting { adjusting = nil; await send(nil, "lights_adjust", next) }
            adjustBusy = false
        }
    }
    private var adjusting: JSON?
    private var adjustBusy = false

    func setRoom(_ room: String, on: Bool) {
        for t in home?.lights(in: room) ?? [] where t.isAvailable { want(t.entity, on ? "on" : "off") }
        act(nil, "room_lights", ["room": .string(room), "on": .bool(on)])
    }
    func run(_ s: LightScene, in room: String) {
        wantedScene = (room, s.id, Date().addingTimeInterval(Self.patience))
        for (e, v) in s.targets.dict { want(e, v["on"].bool == true ? "on" : "off", v) }
        act(nil, "scene", ["room": .string(room), "i": .number(Double(s.id))])
    }
    func setBlind(_ entity: String, _ position: Double, single: Bool) {
        if !single { want(entity, position > 0 ? "open" : "closed", ["position": .number(position)]) }
        act(entity, "position", ["position": .number(position), "single": .bool(single)])
    }
    func setTemperature(_ t: Tile, _ target: Double) {
        wanted[t.entity] = Wanted(state: t.state, attributes: ["temperature": .number(target)], until: Date().addingTimeInterval(Self.patience))
        act(t.entity, "set_temperature", .number(target))
    }

    // MARK: music

    func setVolume(_ entity: String, _ v: Double, final: Bool) {
        wantedVolume[entity] = (v, Date().addingTimeInterval(4))
        if final { act(entity, "volume", .number(v)) }
        else { Task { _ = try? await API.action(entity, "volume", .number(v)) } }
    }
    func group(leader: String, _ entity: String, join: Bool) {
        Task {
            await load("Music") { receive(try await API.post("/api/music/group", ["leader": .string(leader), "entity": .string(entity), "join": .bool(join)])) }
            reloadSoon(2.5)
        }
    }
    func startMusic(_ i: Int) {
        Task {
            await load("Music") { receive(try await API.post("/api/music/start", ["i": .number(Double(i))])) }
            reloadSoon(1.5, 4, 8, 15) // grouping and starting carry on in the background
        }
    }
    func play(_ item: JSON, on players: [String], queue: Bool) {
        guard let first = players.first else { return say("Pick a speaker first") }
        var body = item
        if queue {
            let playing = home?.players.first { players.contains($0.entity) && $0.isActive }
            let lead = playing.map { $0.group.count > 1 ? $0.group[0] : $0.entity } ?? first
            body["players"] = [.string(lead)]
            body["enqueue"] = "add"
            queues[lead] = nil
            say("Added “\(item["name"].text ?? "")” to the queue")
        } else {
            body["players"] = .array(players.map(JSON.string))
            pendingPlay = PendingPlay(item: item, players: players, previousTitle: home?.players.first { $0.entity == first }?.title, until: Date().addingTimeInterval(25))
            sheet = nil
        }
        Task {
            await load("Music") { _ = try await API.post("/api/music/play", body) }
            if errors["Music"] != nil { pendingPlay = nil }
            reloadSoon(1.5, 4, 8)
        }
    }
    private func startedPlaying() {
        guard let p = pendingPlay else { return }
        let lead = home?.players.first { $0.entity == p.players[0] }
        let started = lead?.state == "playing" && lead?.title != nil && (lead?.title != p.previousTitle || lead?.title == p.item["name"].text)
        if started || Date() > p.until { pendingPlay = nil }
    }
    private var queueTitles: [String: String] = [:]
    private func loadQueues() {
        for g in home?.players.nowPlaying ?? [] {
            let e = g[0].entity, title = g[0].title ?? ""
            guard queueTitles[e] != title || queues[e] == nil else { continue }
            queueTitles[e] = title
            queues[e] = queues[e] ?? JSON.object([:])
            Task { if let q = try? await API.get("/api/music/queue?entity=" + API.query(e)) { queues[e] = q } }
        }
    }

    // MARK: messages

    func say(_ text: String) {
        toast = text
        Task { try? await Task.sleep(for: .seconds(2.5)); if toast == text { toast = nil } }
    }

    struct Alert: Identifiable, Equatable {
        enum Level { case warning, offline, done, info }
        var id: String { title + sub }
        var level: Level, symbol: String, title: String, sub = "", fraction: Double? = nil
    }
    private var offlineSince: [String: (at: Date, name: String)] = [:]
    private func noticeOffline() {
        guard let h = raw else { return }
        var gone: [String: String] = [:]
        for t in h.tiles where !t.isAvailable && t.j["notifyOffline"].bool != false { gone[t.entity] = t.room == "Other" ? t.name : "\(t.name) in \(t.room)" }
        for p in h.players where p.state == "unavailable" && p.j["notifyOffline"].bool != false { gone[p.entity] = p.name }
        offlineSince = offlineSince.filter { gone[$0.key] != nil }
        for (e, n) in gone where offlineSince[e] == nil { offlineSince[e] = (Date(), n) }
    }

    /// Most important first: a finished washer, rain about to start, ferry trouble, what's running, what's stopped working.
    func alerts(_ now: Date = Date()) -> [Alert] {
        var top: [Alert] = [], running: [Alert] = []
        for t in home?.tiles ?? [] {
            if t.kind == .appliance {
                let a = Appliance(t, now: now)
                if a.isDone && !isDismissed(t, a) {
                    top.append(a.hasFailed ? Alert(level: .warning, symbol: t.symbol, title: "\(t.name) failed") : Alert(level: .done, symbol: "checkmark.circle", title: "\(t.name) is finished"))
                }
                if let w = a.warning { top.append(Alert(level: .warning, symbol: t.symbol, title: "\(t.name): \(w.lowercased())", sub: a.warningDetail ?? "")) }
                if a.isRunning {
                    let time = a.end.map { "\(Fmt.minutesLeft(until: $0, from: now)) · ready \(Fmt.time($0))" }
                    let doing = t.state == "pause" ? "Paused" : t.j["stateLabels"][t.state].text ?? Fmt.sentence(t.state)
                    let sub = time.map { doing == "Running" ? $0 : "\(doing) · \($0)" } ?? a.label
                    running.append(Alert(level: .info, symbol: t.symbol, title: t.name, sub: sub, fraction: a.fraction))
                }
            }
            if let p = t.problem { top.append(Alert(level: .warning, symbol: "wind", title: "\(t.name): \(p.title.lowercased())", sub: p.sub)) }
        }
        if let r = weather?.rainSummary(now), let s = r.starts {
            let m = Fmt.minutes(until: s, from: now)
            if m <= 30 { top.append(Alert(level: .info, symbol: "umbrella", title: m <= 0 ? "\(r.kind) starting now" : "\(r.kind) in \(m) min", sub: "from \(Fmt.time(s))")) }
        }
        if let a = ferries?.alerts.first(where: \.isWarning) { top.append(Alert(level: .warning, symbol: "exclamationmark.triangle", title: "Ferry disruption", sub: a.text)) }
        // a quick reconnect isn't news, so only after 2 minutes
        let off = offlineSince.values.filter { now.timeIntervalSince($0.at) >= 120 }.map(\.name).sorted()
        var bottom: [Alert] = []
        if off.count == 1 { bottom.append(Alert(level: .offline, symbol: "wifi.slash", title: "\(off[0]) is offline", sub: "Not responding in Home Assistant")) }
        if off.count > 1 { bottom.append(Alert(level: .offline, symbol: "wifi.slash", title: "\(off.count) devices offline", sub: off.joined(separator: ", "))) }
        let feeds = ["Home": "Can't reach home", "Weather": "Weather isn't updating", "Ferries": "Ferry times aren't updating"]
        for k in ["Home", "Weather", "Ferries"] { if let e = errors[k] { bottom.append(Alert(level: .offline, symbol: "wifi.slash", title: feeds[k]!, sub: e)) } }
        return top + running + bottom
    }

    // MARK: screensaver (iPad)

    var saverOn = false
    var keepsAwake: Bool { UserDefaults.standard.object(forKey: "keepAwake") as? Bool ?? true }
    private var lastTouch = Date()
    func touched() { lastTouch = Date() }
    private func checkIdle() {
        guard !saverOn, !isArranging, !isWatching, isWide, UIDevice.current.userInterfaceIdiom == .pad, !showsGallery,
              UserDefaults.standard.object(forKey: "screensaver") as? Bool ?? true else { return }
        var limit = config["screensaver"]["idleSeconds"].number ?? 30
        guard limit > 0 else { return }
        if sheet != nil || showsPlan { limit = max(limit, 120) } // time to read the calendar
        if Date().timeIntervalSince(lastTouch) >= limit { sheet = nil; saverOn = true }
    }

    // MARK: screenshots

    #if DEBUG
    /// `-screen <name>` opens one screen, for the pictures the build checks take.
    private func openForScreenshot() {
        guard let name = UserDefaults.standard.string(forKey: "screen") else { return }
        Task {
            while home == nil || config.isNull { try? await Task.sleep(for: .milliseconds(200)) }
            @MainActor func tile(_ kind: Tile.Kind) -> Sheet? { home?.tiles.first { $0.kind == kind }.map { .tile($0.id) } }
            switch name {
            case "music": tab = .music
            case "now": tab = .now
            case "gallery", "gallery-full", "gallery-light": showsGallery = true
            case "plan", "plan-edit": showsPlan = true
            case "light": sheet = tile(.toggle)
            case "blinds": sheet = tile(.cover)
            case "scenes": sheet = home?.scenes.keys.first.map { .scenes($0) }
            case "browse": sheet = .browse
            case "week": sheet = .week
            case "visualizer", "visualizer-full": tab = .music; sheet = .visualizer
            case "ferry": sheet = ferries?.lines().first.map { .ferry(line: $0.line, destination: $0.destination) }
            case "guide": sheet = .guide
            case "calendar", "calendar-week", "calendar-agenda":
                UserDefaults.standard.set(name == "calendar" ? "Month" : name == "calendar-week" ? "Week" : "Agenda", forKey: "calendarMode")
                sheet = .calendar
            case "settings": sheet = .settings
            case "share": sheet = .share
            case "saver": saverOn = true
            default: break
            }
        }
    }
    #endif
}
