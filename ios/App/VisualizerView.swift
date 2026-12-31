import SwiftUI
import WebKit

/// Moving pictures for the music: put them on the projector or this screen, pick a scene, fix the timing.
/// The scene and the timing are the dashboard's, so they're the same on every screen.
struct VisualizerView: View {
    @Environment(Store.self) private var store
    @State private var scene: String?
    @State private var delay: Double?
    @State private var status: String?
    @State private var isBusy = false
    @State private var isOpen = false
    @State private var saving: Task<Void, Never>?

    private static let names = ["auto": "Change by itself"]
    private var config: JSON { store.config["visualizer"] }

    var body: some View {
        let scene = scene ?? config["scene"].string ?? "auto", delay = delay ?? config["delayMs"].number ?? 0
        Window("Visualizer", subtitle: status ?? "Moves with what Music Assistant plays on the speakers") {
            Flow {
                Chip("Show on projector", symbol: "tv", isOn: true) { project(true) }
                Chip("Stop", isOn: false) { project(false) }
            }
            .disabled(isBusy).opacity(isBusy ? 0.5 : 1)
            Chip("Open on this screen", symbol: "sparkles", isOn: false) { isOpen = true }
            SectionTitle("Scene")
            Flow {
                ForEach(config["scenes"].strings, id: \.self) { s in
                    Chip(Self.names[s] ?? Fmt.sentence(s), isOn: s == scene) { self.scene = s; save(["scene": .string(s)]) }
                }
            }
            SectionTitle("Timing", detail: delay == 0 ? "In time" : "\(delay > 0 ? "+" : "−")\(Int(abs(delay))) ms")
            Flow {
                Chip("Picture is late", isOn: false) { shift(delay - 50) }
                Chip("Picture is early", isOn: false) { shift(delay + 50) }
            }
        }
        .task {
            #if DEBUG
            if UserDefaults.standard.string(forKey: "screen") == "visualizer-full" { isOpen = true }
            #endif
            // what was last chosen, perhaps on another screen
            guard let j = try? await API.get("/api/visualizer"), saving == nil else { return }
            self.scene = j["scene"].string
            self.delay = j["delayMs"].number
        }
        .fullScreenCover(isPresented: $isOpen) { VisualizerScreen(isDemo: store.home?.isDemo == true).environment(store) }
    }

    private func project(_ show: Bool) {
        isBusy = true
        status = show ? "Opening on the projector…" : "Stopping…"
        Task {
            do {
                _ = try await API.post("/api/visualizer", ["action": show ? "show" : "hide"])
                status = show ? "Showing on the projector" : "Stopped"
            } catch { status = error.localizedDescription }
            isBusy = false
        }
    }
    private func shift(_ ms: Double) {
        let v = min(3000, max(-1000, ms))
        delay = v
        save(["delayMs": .number(v)])
    }
    /// One after the other, so quick taps can't arrive in the wrong order.
    private func save(_ change: JSON) {
        let before = saving
        saving = Task {
            await before?.value
            do { _ = try await API.post("/api/visualizer", change) } catch { status = "Not saved: \(error.localizedDescription)" }
        }
    }
}

/// The dashboard's own visualizer page, over the whole screen.
private struct VisualizerScreen: View {
    var isDemo: Bool
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var idleTimer = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.ignoresSafeArea()
            if let url = API.url("/visualizer.html" + (isDemo ? "?demo" : "")) { WebPage(url: url).ignoresSafeArea() }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    .frame(width: 44, height: 44).background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain).padding(20).accessibilityLabel("Close")
        }
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .onAppear {
            store.isWatching = true
            idleTimer = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            store.isWatching = false
            store.touched()
            UIApplication.shared.isIdleTimerDisabled = idleTimer
        }
    }
}

private struct WebPage: UIViewRepresentable {
    var url: URL
    func makeUIView(context: Context) -> WKWebView {
        let v = WKWebView()
        v.isOpaque = false
        v.backgroundColor = .black
        v.scrollView.isScrollEnabled = false
        v.scrollView.contentInsetAdjustmentBehavior = .never
        v.load(URLRequest(url: url))
        return v
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
