# NDSM for iPhone and iPad

A native SwiftUI app for the dashboard, with widgets. It talks to the same add-on on the Pi as the web page (`/api/…`), so scenes, tiles and rooms still come from `config.json`. Changing those needs no new build. The web dashboard keeps working next to it.

- **iPhone:** Now, Music and Home tabs. **iPad:** everything on one screen, with the screensaver, which can also dim the display.
- **Floor plan:** the map button above the rooms, once the dashboard has a floor plan. Tap a room or device to switch it, press and hold for more, Arrange to move things. The layout is the one saved on the Pi, shared with the web page.
- **Music visualizer:** the sparkle button next to the music search shows it on the projector or this screen, with the scene and timing shared with the web page.
- **Widgets:** *Room* (pick a room: lights, blinds, scenes, all off), *Ferries and weather*, both in Home Screen and Lock Screen sizes, and *Light scenes* (pick a light: its scenes from the Hue app and its built-in effects). For Hue scenes, give the light a zone of its own in the Hue app with the same name as its tile and save scenes there.
- **Control Center, Lock Screen corners, Action button** (iOS 18+): *Room lights*.
- **Siri and Shortcuts:** "Next ferry in NDSM", "Turn off Bedroom in NDSM".

Needs iOS or iPadOS 17 and Xcode 16 or later.

## Put it on your devices

1. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig` and fill in your bundle ID, team ID and (optional) the dashboard's address. Git ignores this file: the repository is public.
2. Open `NDSM.xcodeproj`, pick your iPhone or iPad at the top, and press Run. The first time, the device asks you to turn on Developer Mode (Settings → Privacy & Security).
3. If you left the address out, the app asks for it once.
4. Long-press the Home Screen → Edit → Add Widget → **NDSM**.

With a paid developer account the app runs for a year before it needs a new build. To install without a cable, use TestFlight (each build lasts 90 days).

**Address:** give it two, the Tailscale address and the Pi's own (e.g. `192.168.1.10`), in `Local.xcconfig` or in the app's Settings. The app and its widgets use whichever answers: at home that works without Tailscale, away from home Tailscale has to be on (its VPN On Demand setting keeps it on). iOS asks once whether the app may use the local network.

## How it's put together

| Folder | What's in it |
|---|---|
| `Shared/` | The API client, the models and their logic, the intents and the widgets' drawing. Built into both the app and the widgets. |
| `App/` | The screens. `Store.swift` keeps the data fresh and shows a tap's result before Home Assistant confirms it. |
| `Widgets/` | Timelines and configuration. |
| `Tests/` | Tests of the logic in `Shared/`. |

New files in these folders join the build by themselves. `.github/workflows/ios.yml` builds the app, runs the tests and takes screenshots against the dashboard's mock data for each pull request that touches `ios/`.
