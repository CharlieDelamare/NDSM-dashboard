import SwiftUI

/// The shared calendar: a month, and what's coming up from the day you tap.
struct CalendarView: View {
    struct Event: Identifiable {
        var id: Int, title: String, location: String?, isAllDay: Bool, start: Date, end: Date
        var first: String, last: String // days, "2026-12-28", both included

        init?(_ i: Int, _ j: JSON) {
            let allDay = j["allDay"].bool == true
            func date(_ s: String?) -> Date? { allDay ? s.flatMap(Fmt.day(from:)) : Fmt.date(s) }
            guard let s = date(j["start"].string) else { return nil }
            isAllDay = allDay; id = i; title = j["title"].text ?? "Busy"; location = j["location"].text
            start = s; end = date(j["end"].string) ?? s
            first = Fmt.day(s)
            // an event that ends at midnight (every all-day one does) isn't on the day after
            last = max(first, Fmt.day(max(s, end.addingTimeInterval(-1))))
        }
        func isOn(_ day: String) -> Bool { first <= day && last >= day }
        func when(on day: String) -> String {
            let until = first != last && day != last ? Fmt.day(from: last).map { " · until " + Fmt.brief($0) } ?? "" : ""
            if isAllDay { return "All day" + until }
            if first == last { return "\(Fmt.time(start)) – \(Fmt.time(end))" }
            return (day == first ? "From \(Fmt.time(start))" : day == last ? "Until \(Fmt.time(end))" : "All day") + until
        }
    }

    @Environment(Store.self) private var store
    @State private var month = Fmt.calendar.dateInterval(of: .month, for: Date())!.start
    @State private var day = Fmt.day(Date())
    @State private var events: [Event]?
    @State private var name = ""
    @State private var choices: [JSON]?
    @State private var problem: String?

    var body: some View {
        Window(Fmt.month(month), subtitle: name.isEmpty ? nil : name) {
            RoundButton(symbol: "chevron.left", label: "Previous month") { step(-1) }
            RoundButton(symbol: "chevron.right", label: "Next month") { step(1) }
        } content: {
            if let choices { choose(choices) }
            else if let problem, events == nil { WarningBox(title: "The calendar didn't load", sub: problem) }
            else {
                grid
                if events == nil { ProgressView().frame(maxWidth: .infinity) } else { upcoming }
            }
        }
        .task(id: month) {
            while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(60)) }
        }
    }

    private func load() async {
        do {
            let j = try await API.get("/api/calendar?month=" + String(Fmt.day(month).prefix(7)), timeout: 30)
            guard !Task.isCancelled else { return }
            problem = nil
            choices = j["choose"].isNull ? nil : j["choose"].list
            guard choices == nil else { return }
            name = (j["name"].text ?? "") + (j["demo"].bool == true ? " (demo)" : "")
            events = j["events"].list.enumerated().compactMap { Event($0.offset, $0.element) }
                .sorted { ($0.first, $0.isAllDay ? 0 : 1, $0.start) < ($1.first, $1.isAllDay ? 0 : 1, $1.start) }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
    private func step(_ n: Int) {
        month = Fmt.calendar.date(byAdding: .month, value: n, to: month)!
        events = nil
        let today = Fmt.day(Date()), first = Fmt.day(month)
        day = today.prefix(7) == first.prefix(7) ? today : first
    }

    private var weeks: [[Date]] {
        let cal = Fmt.calendar, end = cal.date(byAdding: .month, value: 1, to: month)!
        var start = cal.dateInterval(of: .weekOfYear, for: month)!.start, out: [[Date]] = []
        while start < end {
            out.append((0..<7).map { cal.date(byAdding: .day, value: $0, to: start)! })
            start = cal.date(byAdding: .day, value: 7, to: start)!
        }
        return out
    }

    private var grid: some View {
        let today = Fmt.day(Date())
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { Text($0).font(.caption.weight(.semibold)).foregroundStyle(C.muted).frame(maxWidth: .infinity) }
            }
            ForEach(weeks, id: \.[0]) { week in
                HStack(alignment: .top, spacing: 4) { ForEach(week, id: \.self) { cell($0, today: today) } }
            }
        }
    }

    private func cell(_ date: Date, today: String) -> some View {
        let d = Fmt.day(date), on = (events ?? []).filter { $0.isOn(d) }, isOut = d.prefix(7) != Fmt.day(month).prefix(7)
        return Button { day = d } label: {
            VStack(alignment: store.isWide ? .leading : .center, spacing: 3) {
                Text("\(Fmt.calendar.component(.day, from: date))").font(.subheadline.weight(d == today ? .bold : .medium))
                    .foregroundStyle(d == today ? C.bg : C.text).frame(width: 26, height: 26).background(d == today ? C.emerald : .clear, in: Circle())
                if store.isWide {
                    ForEach(on.prefix(on.count > 3 ? 2 : 3)) { e in
                        Text(e.isAllDay || e.first != e.last ? e.title : "\(Fmt.time(e.start)) \(e.title)").font(.caption2.weight(.medium)).lineLimit(1)
                            .padding(.horizontal, 5).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading)
                            .background(e.isAllDay || e.first != e.last ? C.emeraldDeep : C.panel, in: RoundedRectangle(cornerRadius: 5))
                    }
                    if on.count > 3 { Text("+\(on.count - 2) more").font(.caption2).foregroundStyle(C.muted) }
                } else {
                    HStack(spacing: 3) { ForEach(on.prefix(3)) { _ in Circle().fill(C.rustLight).frame(width: 5, height: 5) } }.frame(height: 6)
                }
            }
            .padding(5).frame(maxWidth: .infinity, minHeight: store.isWide ? 92 : 48, alignment: .top)
            .background(C.tile.opacity(isOut ? 0.4 : 1), in: RoundedRectangle(cornerRadius: 10))
            .overlay { if d == day { RoundedRectangle(cornerRadius: 10).strokeBorder(C.rustLight, lineWidth: 1.5) } }
            .opacity(isOut ? 0.5 : 1)
        }
        .buttonStyle(.plain).accessibilityLabel("\(Fmt.longDay(date)), \(on.count) events")
    }

    /// The day you picked, then the days after it with something on.
    private var agenda: [(day: String, events: [Event])] {
        guard var date = Fmt.day(from: day) else { return [] }
        var out: [(String, [Event])] = []
        for i in 0..<60 where out.count < 12 {
            let d = Fmt.day(date), on = (events ?? []).filter { i == 0 ? $0.isOn(d) : $0.first == d } // a long event is listed once
            if i == 0 || !on.isEmpty { out.append((d, on)) }
            date = Fmt.calendar.date(byAdding: .day, value: 1, to: date)!
        }
        return out
    }

    private var upcoming: some View {
        let today = Fmt.day(Date()), tomorrow = Fmt.day(Fmt.calendar.date(byAdding: .day, value: 1, to: Date())!)
        return ForEach(agenda, id: \.day) { d, list in
            let date = Fmt.day(from: d) ?? Date()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(d == today ? "Today" : d == tomorrow ? "Tomorrow" : Fmt.weekday(date)).fontWeight(.semibold)
                    Text(Fmt.dayMonth(date)).foregroundStyle(C.muted)
                }
                if list.isEmpty { Text("Nothing planned").foregroundStyle(C.muted) }
                ForEach(list) { e in
                    HStack(spacing: 12) {
                        Capsule().fill(e.isAllDay ? C.emerald : C.rust).frame(width: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).fontWeight(.semibold)
                            Text([e.when(on: d), e.location].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(C.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .fixedSize(horizontal: false, vertical: true).padding(12).background(C.tile, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .font(.subheadline)
        }
    }

    @ViewBuilder private func choose(_ list: [JSON]) -> some View {
        if list.isEmpty {
            Text("No calendar in Home Assistant yet").font(.headline)
            Text("Add yours there with the Remote Calendar integration, using the calendar's secret iCal address from Google Calendar's settings. Then open this again.").foregroundStyle(C.muted)
        } else {
            Text("Which calendar should this show?").font(.headline)
            Flow {
                ForEach(Array(list.enumerated()), id: \.offset) { _, c in
                    Chip(c["name"].text ?? "", isOn: false) {
                        Task {
                            do { _ = try await API.post("/api/calendar/choose", ["entity": c["entity"]]); await load() }
                            catch { choices = nil; problem = error.localizedDescription }
                        }
                    }
                }
            }
            Text("You choose once. Anyone on your Wi-Fi who opens the dashboard can see it.").font(.footnote).foregroundStyle(C.muted)
        }
    }
}
