import AppIntents
import SwiftUI
import WidgetKit

@main
struct NDSMWidgets: WidgetBundle {
    var body: some Widget {
        RoomWidget()
        LightWidget()
        NowWidget()
        if #available(iOS 18.0, *) { RoomLightsControl() }
    }
}

// MARK: a room

struct PickRoomIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Room"
    static let description = IntentDescription("Choose which room the widget shows.")
    @Parameter(title: "Room") var room: RoomEntity?
}

struct RoomWidget: Widget {
    struct Entry: TimelineEntry { var date: Date, room: String, home: Home?, message: String? }

    struct Provider: AppIntentTimelineProvider {
        func placeholder(in context: Context) -> Entry { Entry(date: .now, room: "Living room", home: nil, message: "Connecting") }
        func snapshot(for i: PickRoomIntent, in context: Context) async -> Entry { await entry(i) }
        func timeline(for i: PickRoomIntent, in context: Context) async -> Timeline<Entry> {
            let e = await entry(i)
            // a failed load is tried again sooner: Tailscale or the Wi-Fi may just be waking up
            return Timeline(entries: [e], policy: .after(.now.addingTimeInterval(e.home == nil ? 300 : 900)))
        }
        private func entry(_ i: PickRoomIntent) async -> Entry {
            do {
                let h = HomeFeed.applyExpected(to: try await HomeFeed.load())
                return Entry(date: .now, room: i.room?.id ?? h.rooms.first ?? "Home", home: h, message: nil)
            } catch {
                return Entry(date: .now, room: i.room?.id ?? "Home", home: nil, message: note(error))
            }
        }
    }

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "room", intent: PickRoomIntent.self, provider: Provider()) { e in
            Sized { RoomWidgetView(room: e.room, home: e.home, message: e.message, family: $0) }.widgetURL(URL(string: "ndsm://home"))
        }
        .configurationDisplayName("Room")
        .description("One room's lights, blinds and scenes.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: one light's scenes

struct PickLightIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Light"
    static let description = IntentDescription("Choose which light the widget shows.")
    @Parameter(title: "Light") var light: LightEntity?
}

struct LightWidget: Widget {
    struct Entry: TimelineEntry { var date: Date, name: String, tile: Tile?, message: String? }

    struct Provider: AppIntentTimelineProvider {
        func placeholder(in context: Context) -> Entry { Entry(date: .now, name: "Light", tile: nil, message: "Connecting") }
        func snapshot(for i: PickLightIntent, in context: Context) async -> Entry { await entry(i).0 }
        func timeline(for i: PickLightIntent, in context: Context) async -> Timeline<Entry> {
            let (e, loaded) = await entry(i)
            return Timeline(entries: [e], policy: .after(.now.addingTimeInterval(loaded ? 900 : 300)))
        }
        private func entry(_ i: PickLightIntent) async -> (Entry, Bool) {
            do {
                let h = HomeFeed.applyExpected(to: try await HomeFeed.load())
                let t = i.light.map { l in h.tiles.first { $0.entity == l.id } } ?? h.lightsWithLooks.first
                return (Entry(date: .now, name: t?.name ?? i.light?.name ?? "Light", tile: t, message: nil), true)
            } catch {
                return (Entry(date: .now, name: i.light?.name ?? "Light", tile: nil, message: note(error)), false)
            }
        }
    }

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "light", intent: PickLightIntent.self, provider: Provider()) { e in
            Sized { LightWidgetView(name: e.name, tile: e.tile, message: e.message, family: $0) }.widgetURL(URL(string: "ndsm://home"))
        }
        .configurationDisplayName("Light scenes")
        .description("One light's Hue scenes and effects.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: ferries and weather

struct NowWidget: Widget {
    struct Entry: TimelineEntry {
        var date: Date
        var ferries: Ferries? = nil, weather: Weather? = nil, home: Home? = nil, towardsHome: Bool, message: String? = nil
    }

    struct Provider: TimelineProvider {
        func placeholder(in context: Context) -> Entry { Entry(date: .now, towardsHome: false) }
        func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
            Task { completion(await load()) }
        }
        func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
            Task {
                let e = await load()
                // one picture a minute, so "in 6 min" stays right between loads
                let start = Fmt.calendar.dateInterval(of: .minute, for: e.date)?.start ?? e.date
                let later: [Entry] = e.ferries == nil ? [] : (1...40).map { m -> Entry in
                    var next = e
                    next.date = start.addingTimeInterval(Double(m) * 60)
                    return next
                }
                completion(Timeline(entries: [e] + later, policy: .after(e.date.addingTimeInterval(e.ferries == nil ? 300 : 900))))
            }
        }
        private func load() async -> Entry {
            let towardsHome = Settings.widgetFerriesHome
            async let f = API.get(towardsHome ? "/api/ferries?dir=home" : "/api/ferries")
            async let w = API.get("/api/weather")
            async let h = HomeFeed.load()
            var e = Entry(date: .now, towardsHome: towardsHome)
            do { e.ferries = Ferries(try await f) } catch { e.message = note(error) }
            if let j = try? await w { Settings.cache(j, for: "/api/weather"); e.weather = Weather(j) }
            // without a connection, a forecast from earlier today still holds
            else if let j = Settings.cached("/api/weather", maxAge: 6 * 3600) { e.weather = Weather(j) }
            e.home = try? await h
            return e
        }
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "now", provider: Provider()) { e in
            Sized {
                NowWidgetView(ferries: e.ferries, weather: e.weather, home: e.home, towardsHome: e.towardsHome, message: e.message, date: e.date, family: $0)
            }
            .widgetURL(URL(string: "ndsm://now"))
        }
        .configurationDisplayName("Ferries and weather")
        .description("The next boats, the weather and rain for the next 2 hours.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private func note(_ error: Error) -> String {
    (error as? DashboardError).map { $0 == .notSetUp ? "Open the app to set it up" : $0 == .noAnswer ? "Not at home? Turn on Tailscale" : $0.message } ?? "Can't reach home"
}

/// Hands a view the size it's drawn at, on the dashboard's dark green.
private struct Sized<V: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder var content: (WidgetFamily) -> V
    var body: some View { content(family).containerBackground(C.panel, for: .widget) }
}

// MARK: Control Center, the Lock Screen's corners and the Action button

@available(iOS 18.0, *)
struct RoomControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Room"
    @Parameter(title: "Room") var room: RoomEntity?
}

@available(iOS 18.0, *)
struct RoomLightsControl: ControlWidget {
    struct Value { var room: String, isOn: Bool }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: RoomControlIntent) -> Value { Value(room: configuration.room?.id ?? "Living room", isOn: true) }
        func currentValue(configuration: RoomControlIntent) async throws -> Value {
            let h = HomeFeed.applyExpected(to: try await HomeFeed.load())
            let room = configuration.room?.id ?? h.rooms.first ?? "Home"
            return Value(room: room, isOn: h.anyLightOn(in: room))
        }
    }

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "room-lights", provider: Provider()) { v in
            ControlWidgetToggle(v.room, isOn: v.isOn, action: RoomLightsIntent(v.room, on: !v.isOn)) { on in
                Label(on ? "On" : "Off", systemImage: on ? "lightbulb.fill" : "lightbulb")
            }
            .tint(C.rust)
        }
        .displayName("Room lights")
        .description("Every light in a room, on or off.")
        .promptsForUserConfiguration()
    }
}
