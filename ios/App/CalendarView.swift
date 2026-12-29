import SwiftUI

/// The shared calendar: a month with what's coming up from the day you tap, a week, or everything ahead.
struct CalendarView: View {
    struct Event: Identifiable {
        var id: String, title: String, location: String?, isAllDay: Bool, start: Date, end: Date
        var first: String, last: String // days, "2026-12-28", both included

        init?(_ j: JSON) {
            let allDay = j["allDay"].bool == true
            func date(_ s: String?) -> Date? { allDay ? s.flatMap(Fmt.day(from:)) : Fmt.date(s) }
            guard let s = date(j["start"].string) else { return nil }
            isAllDay = allDay; title = j["title"].text ?? "Busy"; location = j["location"].text
            start = s; end = date(j["end"].string) ?? s
            id = "\(s.timeIntervalSince1970) \(end.timeIntervalSince1970) \(title)"
            first = Fmt.day(s)
            // an event that ends at midnight (every all-day one does) isn't on the day after
            last = max(first, Fmt.day(max(s, end.addingTimeInterval(-1))))
        }
        func isOn(_ day: String) -> Bool { first <= day && last >= day }
        func when(on day: String, short: Bool = false) -> String {
            let until = !short && first != last && day != last ? Fmt.day(from: last).map { " · until " + Fmt.brief($0) } ?? "" : ""
            if isAllDay { return "All day" + until }
            if first == last { return "\(Fmt.time(start)) – \(Fmt.time(end))" }
            return (day == first ? "From \(Fmt.time(start))" : day == last ? "Until \(Fmt.time(end))" : "All day") + until
        }
    }

    enum Mode: String, CaseIterable { case month = "Month", week = "Week", agenda = "Agenda" }

    @Environment(Store.self) private var store
    @AppStorage("calendarMode") private var mode = Mode.month
    @State private var month = Self.firstOfMonth(Date())
    @State private var day = Fmt.day(Date())
    @State private var loaded: [Date: [Event]] = [:] // by the month asked for
    @State private var pages = 3 // of the agenda, two months each
    @State private var name = ""
    @State private var choices: [JSON]?
    @State private var problem: String?

    var body: some View {
        Window(title, subtitle: name.isEmpty ? nil : name) {
            if mode != .agenda {
                RoundButton(symbol: "chevron.left", label: mode == .week ? "Previous week" : "Previous month") { step(-1) }
                RoundButton(symbol: "chevron.right", label: mode == .week ? "Next week" : "Next month") { step(1) }
            }
        } content: {
            if let choices { choose(choices) }
            else if let problem, loaded.isEmpty { WarningBox(title: "The calendar didn't load", sub: problem) }
            else {
                HStack(spacing: 10) {
                    Picker("View", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                    if isAway { Chip("Today", isOn: false) { day = Fmt.day(Date()); month = Self.firstOfMonth(Date()) } }
                }
                .frame(minHeight: 40) // as tall as the Today button, so nothing moves when it shows
                switch mode {
                case .month: grid
                case .week: week
                case .agenda: EmptyView()
                }
                if loaded[needed[0]] == nil { ProgressView().frame(maxWidth: .infinity) }
                else if mode == .month { list(Self.days(events, from: day, to: Fmt.day(Self.month(month, plus: 2)), max: 12)) }
                else if mode == .agenda { agenda }
            }
        }
        .onChange(of: mode) { if let d = Fmt.day(from: day) { month = Self.firstOfMonth(d) } }
        .task(id: needed) {
            while !Task.isCancelled {
                for m in needed { await load(m) }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private static func firstOfMonth(_ d: Date) -> Date { Fmt.calendar.dateInterval(of: .month, for: d)!.start }
    private static func month(_ d: Date, plus n: Int) -> Date { Fmt.calendar.date(byAdding: .month, value: n, to: d)! }

    /// The months to ask for. Each answer runs from a week before the month to the end of the next one.
    private var needed: [Date] {
        switch mode {
        case .month: [month]
        case .week: [Self.firstOfMonth(weekDays[0])]
        case .agenda: (0..<pages).map { Self.month(Self.firstOfMonth(Date()), plus: $0 * 2) }
        }
    }
    private var events: [Event] { Self.merge(needed.compactMap { loaded[$0] }) }

    /// Neighbouring answers overlap, so an event can be in both.
    nonisolated static func merge(_ lists: [[Event]]) -> [Event] {
        var seen = Set<String>()
        return lists.joined().filter { seen.insert($0.id).inserted }
            .sorted { ($0.first, $0.isAllDay ? 0 : 1, $0.start) < ($1.first, $1.isAllDay ? 0 : 1, $1.start) }
    }
    nonisolated static func parse(_ list: [JSON]) -> [Event] {
        var count: [String: Int] = [:]
        return list.compactMap { j in
            guard var e = Event(j) else { return nil }
            count[e.id, default: 0] += 1 // two that are exactly alike are both shown
            e.id += "#\(count[e.id]!)"
            return e
        }
    }
    /// The first day, then every day after it with something on. A long event is listed once.
    nonisolated static func days(_ events: [Event], from: String, to: String, max: Int = .max) -> [(day: String, events: [Event])] {
        let later = Dictionary(grouping: events.filter { $0.first > from && $0.first < to }, by: \.first)
        let first = [(day: from, events: events.filter { $0.isOn(from) })]
        return first + later.keys.sorted().prefix(max - 1).map { (day: $0, events: later[$0]!) }
    }

    private func load(_ m: Date) async {
        do {
            let j = try await API.get("/api/calendar?month=" + String(Fmt.day(m).prefix(7)), timeout: 30)
            guard !Task.isCancelled else { return }
            problem = nil
            choices = j["choose"].isNull ? nil : j["choose"].list
            guard choices == nil else { return }
            name = (j["name"].text ?? "") + (j["demo"].bool == true ? " (demo)" : "")
            loaded[m] = Self.parse(j["events"].list)
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private var title: String {
        switch mode {
        case .month: Fmt.month(month)
        case .week: "\(Fmt.shortDate(weekDays[0])) – \(Fmt.shortDate(weekDays[6]))"
        case .agenda: "Coming up"
        }
    }
    private var isAway: Bool {
        switch mode {
        case .month: month != Self.firstOfMonth(Date())
        case .week: !weekDays.contains { Fmt.day($0) == Fmt.day(Date()) }
        case .agenda: false
        }
    }
    private func step(_ n: Int) {
        if mode == .week {
            guard let d = Fmt.calendar.date(byAdding: .day, value: 7 * n, to: Fmt.day(from: day) ?? Date()) else { return }
            day = Fmt.day(d); month = Self.firstOfMonth(d)
        } else {
            month = Self.month(month, plus: n)
            let today = Fmt.day(Date()), first = Fmt.day(month)
            day = today.prefix(7) == first.prefix(7) ? today : first
        }
    }

    private var weekDays: [Date] {
        let start = Fmt.calendar.dateInterval(of: .weekOfYear, for: Fmt.day(from: day) ?? Date())!.start
        return (0..<7).map { Fmt.calendar.date(byAdding: .day, value: $0, to: start)! }
    }

    /// Seven columns on an iPad, seven rows on a phone.
    @ViewBuilder private var week: some View {
        let today = Fmt.day(Date()), all = events
        if store.isWide {
            HStack(alignment: .top, spacing: 6) {
                ForEach(weekDays, id: \.self) { date in
                    let d = Fmt.day(date)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Fmt.shortDay(date)).font(.subheadline.weight(.semibold)).foregroundStyle(d == today ? C.emerald : C.text)
                        ForEach(all.filter { $0.isOn(d) }) { e in
                            let isLong = e.isAllDay || e.first != e.last, dim = isLong ? C.text.opacity(0.8) : C.muted
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.when(on: d, short: true)).font(.caption2).foregroundStyle(dim)
                                Text(e.title).font(.caption.weight(.semibold)).lineLimit(3)
                                if let l = e.location { Text(l).font(.caption2).foregroundStyle(dim).lineLimit(2) }
                            }
                            .padding(7).frame(maxWidth: .infinity, alignment: .leading)
                            .background(isLong ? C.emeraldDeep : C.panel, in: RoundedRectangle(cornerRadius: 8))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(7).frame(maxWidth: .infinity, minHeight: 620, alignment: .topLeading)
                    .background(C.tile, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { if d == today { RoundedRectangle(cornerRadius: 12).strokeBorder(C.emerald, lineWidth: 1.5) } }
                }
            }
        } else if loaded[needed[0]] != nil {
            list(weekDays.map { d in (day: Fmt.day(d), events: all.filter { $0.isOn(Fmt.day(d)) }) })
        }
    }

    @ViewBuilder private var agenda: some View {
        let end = Self.month(Self.firstOfMonth(Date()), plus: pages * 2)
        list(Self.days(events, from: Fmt.day(Date()), to: Fmt.day(end)))
        if needed.contains(where: { loaded[$0] == nil }) { ProgressView().frame(maxWidth: .infinity) }
        else { Chip("Show events after \(Fmt.month(Self.month(end, plus: -1)))", isOn: false) { pages += 1 }.frame(maxWidth: .infinity) }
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
        let today = Fmt.day(Date()), all = events
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { Text($0).font(.caption.weight(.semibold)).foregroundStyle(C.muted).frame(maxWidth: .infinity) }
            }
            ForEach(weeks, id: \.[0]) { week in
                HStack(alignment: .top, spacing: 4) { ForEach(week, id: \.self) { cell($0, today: today, all: all) } }
            }
        }
    }

    private func cell(_ date: Date, today: String, all: [Event]) -> some View {
        let d = Fmt.day(date), on = all.filter { $0.isOn(d) }, isOut = d.prefix(7) != Fmt.day(month).prefix(7)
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

    private func list(_ days: [(day: String, events: [Event])]) -> some View {
        let today = Fmt.day(Date()), tomorrow = Fmt.day(Fmt.calendar.date(byAdding: .day, value: 1, to: Date())!)
        return ForEach(days, id: \.day) { d, list in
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
                            do { _ = try await API.post("/api/calendar/choose", ["entity": c["entity"]]); await load(needed[0]) }
                            catch { choices = nil; problem = error.localizedDescription }
                        }
                    }
                }
            }
            Text("You choose once. Anyone on your Wi-Fi who opens the dashboard can see it.").font(.footnote).foregroundStyle(C.muted)
        }
    }
}
