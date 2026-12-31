import SwiftUI

struct MusicView: View {
    var inPanel = false
    @Environment(Store.self) private var store

    var body: some View {
        let players = store.home?.players ?? [], groups = players.nowPlaying
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Music").font(.serif(24)).frame(minHeight: 40)
                HStack(spacing: 10) {
                    Button { store.sheet = .browse } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass").foregroundStyle(C.emerald)
                            Text("Search music").foregroundStyle(C.muted)
                            Spacer()
                        }
                        .padding(.horizontal, 16).frame(height: 50).background(C.tile, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    if !store.config["visualizer"].isNull {
                        Button { store.sheet = .visualizer } label: {
                            Image(systemName: "sparkles").font(.system(size: 19)).foregroundStyle(C.emerald)
                                .frame(width: 50, height: 50).background(C.tile, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain).accessibilityLabel("Music visualizer")
                    }
                }
                starts
                if let p = store.pendingPlay {
                    NowPlaying(members: p.players.compactMap { e in players.first { $0.entity == e } }, starting: p.item)
                }
                let busy = Set(store.pendingPlay?.players ?? [])
                ForEach(groups.filter { !busy.contains($0[0].entity) }, id: \.[0].entity) { NowPlaying(members: $0) }
                if groups.isEmpty && store.pendingPlay == nil { nothing }
                if !players.isEmpty {
                    SectionTitle("Speakers")
                    let playing = Set(groups.flatMap { $0 }.map(\.entity))
                    ForEach(players) { SpeakerRow(player: $0, all: players, isPlaying: playing.contains($0.entity)) }
                }
                if let e = store.errors["Music"] { Text(e).font(.footnote).foregroundStyle(C.red) }
            }
            .padding(16)
        }
        .refreshable { await store.reload() }
    }

    @ViewBuilder private var starts: some View {
        let list = store.config["musicStart"].list, shortcuts = store.config["musicShortcuts"].list
        if !list.isEmpty || !shortcuts.isEmpty {
            Flow {
                ForEach(Array(list.enumerated()), id: \.offset) { i, m in
                    Chip(m["name"].text ?? "Play", symbol: Symbols.named(m["icon"].string, else: "play.fill"), isOn: true) { store.startMusic(i) }
                }
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { _, m in
                    let name = m["shortcut"].text ?? m["name"].text ?? ""
                    if let url = URL(string: "shortcuts://run-shortcut?name=" + API.query(name)) {
                        Chip(m["name"].text ?? name, symbol: Symbols.named(m["icon"].string, else: "play.fill"), isOn: true) { UIApplication.shared.open(url) }
                    }
                }
            }
        }
    }

    private var nothing: some View {
        Button { store.sheet = .browse } label: {
            HStack(spacing: 16) {
                Artwork(path: nil, symbol: "magnifyingglass", size: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nothing playing").font(.caption.weight(.semibold)).foregroundStyle(C.muted)
                    Text("Pick something to play").font(.headline)
                }
                Spacer(minLength: 0)
            }
            .padding(16).background(C.tile, in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }
}

private struct NowPlaying: View {
    var members: [Player]
    var starting: JSON?
    @Environment(Store.self) private var store

    var body: some View {
        if let p = members.first {
            let queue = store.queues[p.entity] ?? nil, now = queue["current"]
            let art = starting?["image"].string ?? (now["name"].text == p.title ? now["image"].string : nil) ?? p.art
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    Artwork(path: starting == nil ? art : starting?["image"].string, size: 92)
                    VStack(alignment: .leading, spacing: 3) {
                        Text((starting != nil ? "Starting…" : p.state == "playing" ? "Playing" : "Paused") + " · " + members.map(\.name).joined(separator: " + "))
                            .font(.caption.weight(.semibold)).foregroundStyle(C.muted)
                        Text(starting?["name"].text ?? p.title ?? "").font(.headline)
                        Text(starting?["sub"].text ?? p.subtitle).font(.subheadline).foregroundStyle(C.muted)
                        if starting == nil, let d = p.duration, d > 0 { progress(p, d) }
                    }
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 26) {
                    skip("backward.end", "Previous", "previous", p)
                    Button { store.act(p.entity, "play_pause") } label: {
                        Group { if starting != nil { ProgressView().tint(C.bg) } else { Image(systemName: p.state == "playing" ? "pause.fill" : "play.fill") } }
                            .font(.system(size: 24)).foregroundStyle(C.bg).frame(width: 62, height: 62).background(C.text, in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(p.state == "playing" ? "Pause" : "Play")
                    skip("forward.end", "Next", "next", p)
                }
                .disabled(starting != nil)
                if starting == nil, let next = queue["next"]["name"].text {
                    let by = queue["next"]["artist"].text ?? ""
                    (Text("Up next  ").foregroundColor(C.muted).bold() + Text(next + (by.isEmpty ? "" : " · " + by)))
                        .font(.footnote).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                if starting == nil { speakers(p).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(16)
            .background(LinearGradient(colors: [C.tileOn, C.tile], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(C.edge) }
        }
    }

    private func progress(_ p: Player, _ duration: Double) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let at = p.position(at: t.date)
            VStack(spacing: 3) {
                Progress(value: at / duration)
                HStack { Text(Fmt.clock(at)); Spacer(); Text(Fmt.clock(duration)) }.font(.caption2).monospacedDigit().foregroundStyle(C.muted)
            }
            .padding(.top, 4)
        }
    }
    private func skip(_ symbol: String, _ label: String, _ action: String, _ p: Player) -> some View {
        Button { store.act(p.entity, action) } label: {
            Image(systemName: symbol).font(.system(size: 19)).frame(width: 52, height: 52).background(C.panel, in: Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
    /// Tap a speaker to add it to the group or take it out.
    private func speakers(_ lead: Player) -> some View {
        Flow {
            ForEach(store.home?.players ?? []) { m in
                let on = members.contains { $0.entity == m.entity }
                Chip(m.name, symbol: on ? "hifispeaker.fill" : "plus", isOn: on) { store.group(leader: lead.entity, m.entity, join: !on) }
            }
        }
    }
}

/// One volume bar per speaker: drag or tap it; press and hold for the speaker's inputs and power.
private struct SpeakerRow: View {
    var player: Player, all: [Player], isPlaying: Bool
    @Environment(Store.self) private var store
    @State private var dragging: Double?
    @State private var isSideways: Bool?
    @State private var lastSent = Date.distantPast

    var body: some View {
        let v = dragging ?? player.volume, colour = isPlaying ? C.rust : C.emerald
        HStack(spacing: 10) {
            Button { store.act(player.entity, "mute", .bool(!player.isMuted)) } label: {
                Image(systemName: player.isMuted ? "speaker.slash" : "speaker.wave.1").foregroundStyle(player.isMuted ? C.red : C.muted).frame(width: 36, height: 44)
            }
            .buttonStyle(.plain).accessibilityLabel(player.isMuted ? "Unmute \(player.name)" : "Mute \(player.name)")
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    C.tile
                    colour.opacity(0.4).frame(width: geo.size.width * v)
                    colour.frame(width: 3).offset(x: max(0, geo.size.width * v - 3))
                    HStack(spacing: 8) {
                        Image(systemName: player.symbol).foregroundStyle(isPlaying ? C.rustLight : C.emerald)
                        Text(player.name).fontWeight(.semibold)
                        Text(player.status(in: all, labels: store.config["sourceLabels"])).font(.caption).foregroundStyle(C.muted)
                        Spacer()
                        Text("\(Int((v * 100).rounded()))").monospacedDigit().foregroundStyle(C.muted)
                    }
                    .font(.subheadline).lineLimit(1).padding(.horizontal, 14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14)).contentShape(RoundedRectangle(cornerRadius: 14))
                .onTapGesture { p in set(p.x / geo.size.width, done: true) }
                .onLongPressGesture(minimumDuration: 0.45) { if player.sources.count > 1 { store.sheet = .inputs(player.entity) } }
                .simultaneousGesture(DragGesture(minimumDistance: 12)
                    .onChanged { g in
                        // up and down scrolls the page, sideways sets the volume
                        if isSideways == nil { isSideways = abs(g.translation.width) > abs(g.translation.height) }
                        if isSideways == true { set(g.location.x / geo.size.width, done: false) }
                    }
                    .onEnded { g in
                        if isSideways == true { set(g.location.x / geo.size.width, done: true) }
                        isSideways = nil
                    })
            }
            .frame(height: 46).opacity(player.state == "unavailable" ? 0.5 : 1)
            .accessibilityElement(children: .combine).accessibilityLabel("\(player.name) volume")
            .accessibilityValue("\(Int((v * 100).rounded()))")
            .accessibilityAdjustableAction { set(player.volume + ($0 == .increment ? 0.05 : -0.05), done: true) }
            .accessibilityAction(named: "Inputs") { if player.sources.count > 1 { store.sheet = .inputs(player.entity) } }
        }
    }
    private func set(_ x: Double, done: Bool) {
        let v = (min(1, max(0, x)) * 100).rounded() / 100
        dragging = done ? nil : v
        if done || Date().timeIntervalSince(lastSent) > 0.3 { lastSent = Date(); store.setVolume(player.entity, v, final: done) }
    }
}

struct InputsView: View {
    var player: Player
    @Environment(Store.self) private var store
    @State private var asked: (on: Bool, at: Date)? // the speaker takes a few seconds to report back

    var body: some View {
        let on = asked.flatMap { Date().timeIntervalSince($0.at) < 8 ? $0.on : nil } ?? (player.power == "on")
        let stuck = player.j["canPowerOn"].bool == false && !on
        Window(player.name, subtitle: player.power == nil ? "Input" : on ? "On" : stuck ? "Off · switch it on with its remote" : "Off") {
            if player.power != nil {
                RoundButton(symbol: "power", label: "On or off", isOn: on) { asked = (!on, Date()); store.act(player.entity, "power", .bool(!on)) }.disabled(stuck)
            }
        } content: {
            Flow {
                ForEach(player.sources, id: \.self) { s in
                    Chip(Tile.source(s, store.config["sourceLabels"]), isOn: s == player.source) { store.act(player.entity, "source", .string(s)) }
                }
            }
        }
    }
}

struct BrowseView: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @State private var sections: [JSON]?
    @State private var problem: String?
    @AppStorage("browseSpeakers") private var saved = ""
    @FocusState private var isTyping: Bool

    private var chosen: [String] {
        let all = (store.home?.players ?? []).map(\.entity), mine = saved.split(separator: ",").map(String.init).filter(all.contains)
        return mine.isEmpty ? Array(all.prefix(2)) : mine
    }

    var body: some View {
        Window("Search") {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(C.emerald)
                TextField("Artist, album, playlist or song", text: $query).focused($isTyping).submitLabel(.search).autocorrectionDisabled()
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(C.muted) }.accessibilityLabel("Clear") }
            }
            .padding(.horizontal, 16).frame(height: 50).background(C.tile, in: RoundedRectangle(cornerRadius: 16))
            Flow {
                ForEach(store.home?.players ?? []) { p in
                    Chip(p.name, symbol: p.symbol, isOn: chosen.contains(p.entity)) {
                        // kept in the dashboard's order, so the main speaker leads
                        let next = (store.home?.players ?? []).map(\.entity).filter { $0 == p.entity ? !chosen.contains($0) : chosen.contains($0) }
                        saved = next.joined(separator: ",")
                    }
                }
            }
            if let problem { Text("Couldn't load music: \(problem)").foregroundStyle(C.red) }
            else if let sections {
                if sections.isEmpty { Text(query.count < 2 ? "Search for something to play" : "Nothing found for “\(query)”").foregroundStyle(C.muted) }
                ForEach(Array(sections.enumerated()), id: \.offset) { _, s in
                    Text(s["title"].text ?? "").font(.headline).padding(.top, 6)
                    if s["shelf"].bool == true { shelf(s["items"].list) } else { list(s["items"].list) }
                }
            } else { ProgressView().frame(maxWidth: .infinity).padding(30) }
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: query) {
            if !query.isEmpty { try? await Task.sleep(for: .seconds(0.4)) }
            guard !Task.isCancelled else { return }
            let q = query.trimmingCharacters(in: .whitespaces)
            do {
                let j = try await API.get("/api/music/browse?q=" + API.query(q.count >= 2 ? q : ""), timeout: 40)
                sections = j["sections"].list; problem = nil
            } catch is CancellationError {} catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    private static let types = ["artist": "Artist", "album": "Album", "playlist": "Playlist", "track": "Song", "radio": "Radio"]
    private func kind(_ i: JSON) -> String { i["label"].text ?? Self.types[i["type"].string ?? ""] ?? "" }
    private func symbol(_ i: JSON) -> String { i["label"].string == "Station" ? "radio" : i["type"].string == "artist" ? "music.mic" : "opticaldisc" }

    private func shelf(_ items: [JSON]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                    Button { store.play(i, on: chosen, queue: false) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Artwork(path: i["image"].string, symbol: symbol(i), size: 120)
                            Text(i["name"].text ?? "").font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            Text(i["label"].text ?? i["sub"].text.flatMap { $0.isEmpty ? nil : $0 } ?? kind(i)).font(.caption).foregroundStyle(C.muted).lineLimit(1)
                        }
                        .frame(width: 120, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: 178)
    }
    private func list(_ items: [JSON]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, i in
            HStack(spacing: 12) {
                Button { store.play(i, on: chosen, queue: false) } label: {
                    HStack(spacing: 12) {
                        Artwork(path: i["image"].string, symbol: symbol(i), size: 50)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i["name"].text ?? "").font(.subheadline.weight(.semibold))
                            Text([kind(i), i["sub"].text ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(C.muted)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                RoundButton(symbol: "plus", label: "Add to queue") { store.play(i, on: chosen, queue: true) }
            }
        }
    }
}
