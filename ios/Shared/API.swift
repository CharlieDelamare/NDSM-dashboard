import Foundation

/// Settings the app and its widgets share, kept in the app group.
enum Settings {
    static let store: UserDefaults = {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String ?? ""
        return UserDefaults(suiteName: group) ?? .standard
    }()

    /// Where the dashboard is: what was typed in, then what the build came with (the Tailscale address and the
    /// one at home). Whichever answers is used.
    static var addresses: [String] {
        get {
            // `-server http://…` on the command line, for the screenshots
            if let s = UserDefaults.standard.string(forKey: "server"), let a = normalize(s) { return [a] }
            return join(store.stringArray(forKey: "addresses") ?? [], builtIn: Bundle.main.object(forInfoDictionaryKey: "DefaultServer") as? String ?? "")
        }
        set {
            store.set(newValue.compactMap(normalize), forKey: "addresses")
            store.removeObject(forKey: "lastGood")
        }
    }

    static func join(_ saved: [String], builtIn: String) -> [String] {
        let own = builtIn.split(whereSeparator: { $0 == "," || $0.isWhitespace }).compactMap { normalize(String($0)) }
        return (saved + own).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static var lastGood: String? {
        get { store.string(forKey: "lastGood") }
        set { if newValue != lastGood { store.set(newValue, forKey: "lastGood") } }
    }

    /// The address that answered last goes first.
    static var ordered: [String] {
        let all = addresses
        guard let good = lastGood, all.contains(good) else { return all }
        return [good] + all.filter { $0 != good }
    }

    /// "192.168.1.10" -> "http://192.168.1.10:8080"; "home.example.ts.net" -> "https://home.example.ts.net"
    static func normalize(_ text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty else { return nil }
        if !s.contains("://") {
            let host = s.split(separator: ":").first.map(String.init) ?? s
            if host.hasSuffix(".ts.net") { s = "https://" + s }
            else { s = "http://" + s + (s.contains(":") ? "" : ":8080") }
        }
        guard let u = URL(string: s), let scheme = u.scheme, ["http", "https"].contains(scheme), u.host != nil else { return nil }
        return s
    }

    /// The ferry widget's direction: boats leaving NDSM, or boats home.
    static var widgetFerriesHome: Bool {
        get { store.bool(forKey: "widgetFerriesHome") }
        set { store.set(newValue, forKey: "widgetFerriesHome") }
    }

    /// The last good answer for a path, so a widget has something to show without a connection.
    static func cache(_ json: JSON, for key: String) {
        guard let data = try? JSONEncoder().encode(json) else { return }
        store.set(data, forKey: "cache " + key)
        store.set(Date(), forKey: "cached at " + key)
    }
    static func cached(_ key: String, maxAge: TimeInterval) -> JSON? {
        guard let at = store.object(forKey: "cached at " + key) as? Date, Date().timeIntervalSince(at) < maxAge,
              let data = store.data(forKey: "cache " + key) else { return nil }
        return try? JSONDecoder().decode(JSON.self, from: data)
    }
}

struct DashboardError: LocalizedError, Equatable {
    var message: String
    /// No answer at all: not on the home Wi-Fi, and Tailscale is off.
    var unreachable = false
    var errorDescription: String? { message }

    static let notSetUp = DashboardError(message: "Add the dashboard's address in Settings", unreachable: true)
    static let noAnswer = DashboardError(message: "Can't reach the dashboard. Away from home, Tailscale has to be on.", unreachable: true)
}

enum API {
    static var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    /// How long an address gets before the next one is tried alongside it.
    static var patience: TimeInterval = 1
    /// When the address in `Settings.lastGood` last answered.
    private static var lastAnswer = Date.distantPast

    static func get(_ path: String, timeout: TimeInterval = 15) async throws -> JSON {
        try await request(path, body: nil, timeout: timeout)
    }

    static func post(_ path: String, _ body: JSON) async throws -> JSON {
        try await request(path, body: body, timeout: 60)
    }

    static func action(_ entity: String?, _ action: String, _ value: JSON = nil) async throws -> JSON {
        try await post("/api/home/action", ["entity": entity.map(JSON.string) ?? JSON.null, "action": .string(action), "value": value])
    }

    /// Asks these addresses only, for checking what's typed in Settings.
    static func check(_ bases: [String]) async throws -> JSON {
        let (base, json) = try await race(bases, "/api/config", timeout: 10)
        Settings.lastGood = base
        return json
    }

    private static func request(_ path: String, body: JSON?, timeout: TimeInterval) async throws -> JSON {
        let bases = Settings.ordered
        guard !bases.isEmpty else { throw DashboardError.notSetUp }
        let (base, json) = try await answer(bases, path, body: body, timeout: timeout, isFresh: Date().timeIntervalSince(lastAnswer) < 20)
        Settings.lastGood = base
        lastAnswer = Date()
        return json
    }

    /// Questions go to whichever address answers first. A command goes to one address only, and is never repeated
    /// once it may have arrived: a second "toggle" would undo the first. So unless the first address answered
    /// just now (`isFresh`), a harmless question finds out which one to use.
    static func answer(_ bases: [String], _ path: String, body: JSON?, timeout: TimeInterval, isFresh: Bool) async throws -> (base: String, json: JSON) {
        guard let body else { return try await race(bases, path, timeout: timeout) }
        if isFresh || bases.count == 1 {
            do { return (bases[0], try await send(bases[0], path, body: body, timeout: timeout)) }
            catch let e as URLError where bases.count > 1 && neverArrived(e) {} // the network just changed
            catch let e as URLError { throw e.code == .cancelled ? CancellationError() : DashboardError.noAnswer }
        }
        let base = try await race(bases, "/api/build", timeout: 10).base
        do { return (base, try await send(base, path, body: body, timeout: timeout)) }
        catch let e as URLError { throw e.code == .cancelled ? CancellationError() : DashboardError.noAnswer }
    }

    /// The first address gets a head start; the next joins in when it's slow, or at once when it fails.
    static func race(_ bases: [String], _ path: String, timeout: TimeInterval) async throws -> (base: String, json: JSON) {
        enum Event { case answered(String, JSON), failed(Error), waited }
        return try await withThrowingTaskGroup(of: Event.self) { group in
            var next = 0, running = 0, problem: Error = DashboardError.noAnswer
            func start() {
                guard next < bases.count else { return }
                let base = bases[next]
                next += 1; running += 1
                group.addTask {
                    do { return .answered(base, try await send(base, path, body: nil, timeout: timeout)) } catch { return .failed(error) }
                }
                if next < bases.count {
                    group.addTask { try? await Task.sleep(for: .seconds(patience)); return .waited }
                }
            }
            start()
            while let event = try await group.next() {
                switch event {
                case .answered(let base, let json):
                    group.cancelAll()
                    return (base, json)
                case .failed(let e):
                    if Task.isCancelled || (e as? URLError)?.code == .cancelled { throw CancellationError() }
                    running -= 1
                    if let d = e as? DashboardError {
                        guard d.unreachable else { throw d } // the dashboard itself says no: asking elsewhere won't help
                        problem = d
                    }
                    start()
                    if running == 0 { throw problem }
                case .waited: start()
                }
            }
            throw problem
        }
    }

    private static func send(_ base: String, _ path: String, body: JSON?, timeout: TimeInterval) async throws -> JSON {
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: r)
        let json = try? JSONDecoder().decode(JSON.self, from: data), code = (response as? HTTPURLResponse)?.statusCode ?? 0
        // not JSON: something else lives at this address on this network, or the dashboard is restarting
        guard let json else { throw DashboardError(message: "The dashboard answered with an error (\(code))", unreachable: true) }
        guard (200..<300).contains(code) else { throw DashboardError(message: json["error"].text ?? "The dashboard answered with an error (\(code))") }
        return json
    }

    private static func neverArrived(_ e: URLError) -> Bool {
        [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed].contains(e.code)
    }

    /// Pictures and video: the dashboard gives paths ("/api/art?…"), Apple Music gives whole addresses.
    static func url(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("https://") { return URL(string: path) }
        guard path.hasPrefix("/"), let base = Settings.ordered.first else { return nil }
        return URL(string: base + path)
    }

    static func query(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }
}
