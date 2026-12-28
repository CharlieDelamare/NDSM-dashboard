import Foundation

struct Player: Identifiable, Equatable {
    var j: JSON
    var id: String { entity }
    var entity: String { j["entity"].string ?? "" }
    var name: String { j["name"].text ?? entity }
    var state: String { j["state"].text ?? "unavailable" }
    var title: String? { j["title"].text }
    var artist: String? { j["artist"].text }
    var symbol: String { Symbols.named(j["icon"].string, else: "hifispeaker") }
    var volume: Double { j["volume"].number ?? 0 }
    var isMuted: Bool { j["muted"].bool == true }
    var group: [String] { j["group"].strings }
    var sources: [String] { j["sources"].strings }
    var source: String? { j["source"].string }
    var power: String? { j["power"].string }
    var art: String? { j["art"].string }
    var duration: Double? { j["duration"].number }
    var isActive: Bool { (state == "playing" || state == "paused") && title != nil }
    var subtitle: String {
        [artist, j["album"].text, j["via"].text.map { "via " + $0 }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    func position(at now: Date) -> Double {
        let p = j["position"].number ?? 0
        let moved = state == "playing" ? Fmt.date(j["positionAt"].string).map { now.timeIntervalSince($0) } ?? 0 : 0
        return min(duration ?? .infinity, max(0, p + moved))
    }

    private static let words = ["playing": "Playing", "paused": "Paused", "idle": "Idle", "off": "Off", "standby": "Standby", "unavailable": "Unavailable", "on": "On"]
    func status(in players: [Player], labels: JSON) -> String {
        let word = Self.words[state] ?? Fmt.sentence(state)
        let network = ["wifi", "wi-fi", "airplay", "spotify", "network"]
        let onInput = source.map { !network.contains($0.lowercased()) && sources.contains($0) && !$0.lowercased().contains("music assistant") } == true
            && !isActive && !["off", "standby", "unavailable"].contains(state)
        let inGroup = players.contains { $0.group.count > 1 && $0.group.contains(entity) && $0.isActive }
        // the KEF reports its own power; Music Assistant alone says "Idle" whether it's on or in standby
        if let power {
            if isActive || inGroup { return state == "paused" ? "Paused" : "Playing" }
            if ["off", "standby"].contains(power) { return "Off" }
            return onInput ? "On · " + Tile.source(source!, labels) : "On"
        }
        if state == "unavailable" { return "Unavailable" }
        return onInput ? Tile.source(source!, labels) : inGroup && !isActive ? "In group" : word
    }
}

extension Array where Element == Player {
    /// Speakers playing together, the leader first: Music Assistant's groups, else the same song in several places.
    var nowPlaying: [[Player]] {
        var done = Set<String>(), out: [[Player]] = []
        for p in self where !done.contains(p.entity) && p.isActive {
            var members: [Player]
            if p.group.count > 1 && p.group.contains(p.entity) {
                members = p.group.compactMap { e in first { $0.entity == e } }.filter { !done.contains($0.entity) }
            } else {
                members = filter { !done.contains($0.entity) && $0.isActive && $0.title == p.title && $0.artist == p.artist && $0.group.count < 2 }
            }
            if members.isEmpty { members = [p] }
            members.forEach { done.insert($0.entity) }
            out.append(members)
        }
        return out
    }
}
