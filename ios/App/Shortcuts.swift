import AppIntents

/// What Siri and the Shortcuts app offer without any setting up.
struct NDSMShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NextFerryIntent(), phrases: ["Next ferry in \(.applicationName)", "When is the next \(.applicationName) ferry"],
                    shortTitle: "Next ferry", systemImageName: "ferry")
        AppShortcut(intent: RoomOffIntent(), phrases: ["Turn off \(\.$room) in \(.applicationName)", "\(.applicationName) lights off in \(\.$room)"],
                    shortTitle: "Lights off", systemImageName: "lightbulb.slash")
        AppShortcut(intent: RoomOnIntent(), phrases: ["Turn on \(\.$room) in \(.applicationName)", "\(.applicationName) lights on in \(\.$room)"],
                    shortTitle: "Lights on", systemImageName: "lightbulb")
    }
}
