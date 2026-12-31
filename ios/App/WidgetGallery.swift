#if DEBUG
import SwiftUI
import WidgetKit

/// The widgets at their real sizes inside the app, so the build checks can photograph them.
struct WidgetGallery: View {
    @Environment(Store.self) private var store

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if UserDefaults.standard.string(forKey: "screen") == "gallery-full" { full(7, 364, 382); full(7, 338, 354); full(9, 364, 382); full(16, 364, 382) }
                if UserDefaults.standard.string(forKey: "screen") == "gallery-light" {
                    HStack(spacing: 14) { light(.systemSmall, 170, 170, scenes: 4); light(.systemSmall, 170, 170, scenes: 0) }
                    light(.systemMedium, 364, 170, scenes: 4); light(.systemLarge, 364, 382, scenes: 8)
                }
                HStack(spacing: 14) { room(.systemSmall, 170, 170); now(.systemSmall, 170, 170) }
                room(.systemMedium, 364, 170)
                now(.systemMedium, 364, 170)
                room(.systemLarge, 364, 382)
                now(.systemLarge, 364, 382)
            }
            .padding(.vertical, 60).frame(maxWidth: .infinity)
        }
        .background(Color(hex: 0x4A5A66)).ignoresSafeArea()
    }
    /// A room with many lights and blinds, and two rows of scenes.
    private func full(_ count: Int, _ w: CGFloat, _ h: CGFloat) -> some View {
        let names = ["Big lamp", "Fairy lights", "Big Ball", "Bulb", "Main blinds", "Blind 3", "Kitchen blinds"]
        var home = Home(["scenes": ["Living room": .array(["Together", "Evening", "Candle", "Fireplace", "Morning", "Movie"].map { ["name": .string($0)] })]])
        home.tiles = (0..<count).map { i in
            let blind = (4...6).contains(i)
            return Tile(j: ["entity": .string("\(blind ? "cover" : "light").\(i)"), "name": .string(i < 7 ? names[i] : "Spot \(i - 6)"), "room": "Living room",
                            "state": .string(blind ? "open" : "on"), "attributes": ["brightness": 255]])
        }
        return card(RoomWidgetView(room: "Living room", home: home, family: .systemLarge), w, h)
    }
    private func light(_ f: WidgetFamily, _ w: CGFloat, _ h: CGFloat, scenes: Int) -> some View {
        let names = ["Tokyo", "Arctic aurora", "Spring blossom", "Tropical twilight", "Soho", "Galaxy", "Lily", "Savanna sunset"]
        let t = Tile(j: ["entity": "light.fairy", "name": "Fairy Lights", "state": "on",
                         "scenes": .array(names.prefix(scenes).enumerated().map { i, n in ["id": .string("scene.\(i)"), "name": .string(n)] }),
                         "attributes": ["brightness": 255, "effect": "prism", "effect_list": ["off", "candle", "fire", "prism", "sparkle", "opal", "glisten", "underwater", "cosmos"]]])
        return card(LightWidgetView(name: "Fairy Lights", tile: t, family: f), w, h)
    }
    private func room(_ f: WidgetFamily, _ w: CGFloat, _ h: CGFloat) -> some View {
        card(RoomWidgetView(room: store.home?.rooms.first ?? "Home", home: store.home, family: f), w, h)
    }
    private func now(_ f: WidgetFamily, _ w: CGFloat, _ h: CGFloat) -> some View {
        card(NowWidgetView(ferries: store.ferries, weather: store.weather, home: store.home, towardsHome: false, date: Date(), family: f), w, h)
    }
    private func card<V: View>(_ v: V, _ w: CGFloat, _ h: CGFloat) -> some View {
        v.padding(16).frame(width: w, height: h).background(C.panel, in: RoundedRectangle(cornerRadius: 24))
    }
}
#endif
