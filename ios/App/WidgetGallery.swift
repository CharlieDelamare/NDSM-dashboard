#if DEBUG
import SwiftUI
import WidgetKit

/// The widgets at their real sizes inside the app, so the build checks can photograph them.
struct WidgetGallery: View {
    @Environment(Store.self) private var store

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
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
