import Foundation

/// Settings the app and its widgets share, kept in the app group.
enum Settings {
    static let store: UserDefaults = {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String ?? ""
        return UserDefaults(suiteName: group) ?? .standard
    }()

    /// Where the dashboard is. The first is tried first; the others are fallbacks.
    static var addresses: [String] {
        get {
            // `-server http://…` on the command line, for the screenshots
            if let s = UserDefaults.standard.string(forKey: "server"), let a = normalize(s) { return [a] }
            if let saved = store.stringArray(forKey: "addresses"), !saved.isEmpty { return saved }
            return [normalize(Bundle.main.object(forInfoDictionaryKey: "DefaultServer") as? String ?? "")].compactMap { $0 }
        }
        set {
            store.set(newValue.compactMap(normalize), forKey: "addresses")
            store.removeObject(forKey: "lastGood")
        }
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
    /// No answer at all: Tailscale is off, or this isn't the home Wi-Fi.
    var unreachable = false
    var errorDescription: String? { message }

    static let notSetUp = DashboardError(message: "Add the dashboard's address in Settings", unreachable: true)
    static let noAnswer = DashboardError(message: "Can't reach the dashboard. Is Tailscale on?", unreachable: true)
}

enum API {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static func get(_ path: String, timeout: TimeInterval = 15) async throws -> JSON {
        try await request(path, body: nil, timeout: timeout)
    }

    static func post(_ path: String, _ body: JSON) async throws -> JSON {
        try await request(path, body: body, timeout: 60)
    }

    static func action(_ entity: String?, _ action: String, _ value: JSON = nil) async throws -> JSON {
        try await post("/api/home/action", ["entity": entity.map(JSON.string) ?? JSON.null, "action": .string(action), "value": value])
    }

    private static func request(_ path: String, body: JSON?, timeout: TimeInterval) async throws -> JSON {
        let bases = Settings.ordered
        guard !bases.isEmpty else { throw DashboardError.notSetUp }
        for (i, base) in bases.enumerated() {
            guard let url = URL(string: base + path) else { continue }
            // with another address to try, don't wait long for this one
            let wait = body == nil && i < bases.count - 1 ? min(timeout, 6) : timeout
            var r = URLRequest(url: url, timeoutInterval: wait)
            if let body {
                r.httpMethod = "POST"
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.httpBody = try JSONEncoder().encode(body)
            }
            do {
                let (data, response) = try await session.data(for: r)
                let json = try? JSONDecoder().decode(JSON.self, from: data)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code), let json else {
                    throw DashboardError(message: json?["error"].text ?? "The dashboard answered with an error (\(code))")
                }
                Settings.lastGood = base
                return json
            } catch let e as URLError {
                if e.code == .cancelled { throw CancellationError() }
                // A command that may have arrived is never sent again: a second "toggle" would undo the first.
                if body != nil && !neverArrived(e) { throw DashboardError.noAnswer }
            }
        }
        throw DashboardError.noAnswer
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
