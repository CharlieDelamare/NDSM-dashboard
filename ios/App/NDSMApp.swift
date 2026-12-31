import SwiftUI
import WidgetKit

@main
struct NDSMApp: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some SwiftUI.Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(C.emerald)
                .onOpenURL { url in
                    if let tab = RootView.Tab(rawValue: url.host() ?? "") { store.tab = tab }
                }
        }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active { store.start() } else { store.stop() }
            if now == .background { WidgetCenter.shared.reloadAllTimelines() }
        }
    }
}

struct RootView: View {
    enum Tab: String { case now, music, home }
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        GeometryReader { geo in
            ZStack {
                C.bg.ignoresSafeArea()
                if store.needsSetup { SettingsView(isSetup: true) }
                else if geo.size.width < 700 { phone(tab: $store.tab) }
                else if geo.size.width > geo.size.height { landscape(geo.size) }
                else { portrait(geo.size) }
            }
            .onAppear { store.isWide = geo.size.width >= 700 }
            .onChange(of: geo.size.width) { _, w in store.isWide = w >= 700 }
        }
        .accessibilityHidden(store.showsPlan) // VoiceOver stays on the floor plan
        .foregroundStyle(C.text)
        .sheet(item: $store.sheet) { sheet in
            SheetView(sheet: sheet)
                .environment(store)
                .foregroundStyle(C.text)
                .preferredColorScheme(.dark)
                .presentationBackground(C.panel)
        }
        .overlay { if store.showsPlan { PlanView().transition(.opacity) } }
        .overlay(alignment: .bottom) {
            if let t = store.toast {
                Text(t).font(.subheadline.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 11)
                    .background(C.tileOn, in: Capsule()).padding(.bottom, 70).transition(.opacity)
            }
        }
        .overlay { if store.saverOn { SaverView() } }
        .animation(.easeInOut(duration: 0.25), value: store.toast)
        .animation(.easeInOut(duration: 0.2), value: store.showsPlan)
        .animation(.easeInOut(duration: 0.4), value: store.saverOn)
        .statusBarHidden(store.saverOn)
        .persistentSystemOverlays(store.saverOn ? .hidden : .automatic)
        .background(TouchWatcher { store.touched() })
        #if DEBUG
        .overlay { if store.showsGallery { WidgetGallery() } }
        #endif
    }

    private func phone(tab: Binding<Tab>) -> some View {
        TabView(selection: tab) {
            NowView().background(C.bg).tabItem { Label("Now", systemImage: "cloud.sun") }.tag(Tab.now)
            MusicView().background(C.bg).tabItem { Label("Music", systemImage: "music.note") }.tag(Tab.music)
            HomeView().background(C.bg).tabItem { Label("Home", systemImage: "sofa") }.tag(Tab.home)
        }
    }

    private func landscape(_ size: CGSize) -> some View {
        let w = size.width - 40 - 28
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) { ClockPanel(); WeatherPanel(); FerryPanel(fills: true) }.frame(width: w / 3)
            Panel { MusicView(inPanel: true) }.frame(width: w / 3)
            Panel { HomeView(inPanel: true) }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private func portrait(_ size: CGSize) -> some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 14) { ClockPanel(); FerryPanel(fills: true) }
                WeatherPanel(fills: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 14) {
                Panel { MusicView(inPanel: true) }.frame(width: size.width * 0.42)
                Panel { HomeView(inPanel: true) }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }
}

/// Notices every touch, wherever it lands, so the screensaver knows when the iPad was last used.
private struct TouchWatcher: UIViewRepresentable {
    var action: () -> Void

    final class Recognizer: UIGestureRecognizer {
        var action: (() -> Void)?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { action?(); state = .failed }
    }
    final class Probe: UIView {
        let recognizer = Recognizer(target: nil, action: nil)
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            recognizer.cancelsTouchesInView = false
            window?.addGestureRecognizer(recognizer)
        }
    }
    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.isUserInteractionEnabled = false
        v.recognizer.action = action
        return v
    }
    func updateUIView(_ v: Probe, context: Context) { v.recognizer.action = action }
}
