import SwiftUI
import WidgetKit

/// Where the dashboard is, asked once per device.
struct SettingsView: View {
    var isSetup: Bool
    @Environment(Store.self) private var store
    @State private var first = Settings.addresses.first ?? ""
    @State private var second = Settings.addresses.dropFirst().first ?? ""
    @State private var isTesting = false
    @State private var result: (ok: Bool, text: String)?
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage("screensaver") private var screensaver = true
    @AppStorage("dimScreen") private var dims = true

    var body: some View {
        if isSetup { form.frame(maxWidth: 520).padding(.top, 40) } else { form }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isSetup {
                Text("Connect to your dashboard").font(.serif(28)).padding(20)
                fields.padding(20)
                Spacer()
            } else {
                Window("Settings") {
                    fields
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        SectionTitle("iPad").padding(.top, 10)
                        Toggle("Keep the screen on", isOn: $keepAwake)
                        Toggle("Screensaver", isOn: $screensaver)
                        Toggle("Dim the screen with it", isOn: $dims).disabled(!screensaver)
                    }
                }
                .onChange(of: keepAwake) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
            }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Dashboard address", "name.tailnet.ts.net or 192.168.1.10", $first)
            field("Second address (optional)", "192.168.1.10", $second)
            Text("Fill in the Tailscale address and the one at home, and the app and its widgets use whichever answers. Away from home, Tailscale has to be on.").font(.footnote).foregroundStyle(C.muted)
            Button { Task { await save() } } label: {
                HStack { if isTesting { ProgressView() }; Text(isTesting ? "Connecting…" : "Connect") }
                    .font(.headline).foregroundStyle(C.bg).frame(maxWidth: .infinity, minHeight: 50).background(C.emerald, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain).disabled(isTesting || Settings.normalize(first) == nil)
            if let result { Text(result.text).font(.subheadline).foregroundStyle(result.ok ? C.emerald : C.red) }
        }
    }
    private func field(_ title: String, _ prompt: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(C.muted)
            TextField(prompt, text: text).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                .padding(.horizontal, 14).frame(height: 50).background(C.tile, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func save() async {
        isTesting = true
        defer { isTesting = false }
        do {
            let j = try await API.check([first, second].compactMap(Settings.normalize))
            guard !j["build"].isNull else { throw DashboardError(message: "Something answered there, but it isn't the dashboard") }
            let good = Settings.lastGood
            Settings.addresses = [first, second]
            Settings.lastGood = good
            result = (true, "Connected")
            store.restart()
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            result = (false, error.localizedDescription)
        }
    }
}
