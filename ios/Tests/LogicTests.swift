import XCTest
@testable import NDSM

final class LogicTests: XCTestCase {
    private func json(_ s: String) throws -> JSON { try JSONDecoder().decode(JSON.self, from: Data(s.utf8)) }

    func testDatesFromBothSources() {
        XCTAssertEqual(Fmt.date("2026-12-28T22:29:46.130Z")!.timeIntervalSince1970, Fmt.date("2026-12-28T23:29:46.130123+01:00")!.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertNil(Fmt.date("unknown"))
        XCTAssertEqual(Fmt.time(Fmt.date("2026-12-28T22:29:46Z")!), "23:29")
    }

    func testAddresses() {
        XCTAssertEqual(Settings.normalize("192.168.1.10"), "http://192.168.1.10:8080")
        XCTAssertEqual(Settings.normalize("192.168.1.10:9000/"), "http://192.168.1.10:9000")
        XCTAssertEqual(Settings.normalize(" home.example.ts.net "), "https://home.example.ts.net")
        XCTAssertEqual(Settings.normalize("http://pi.local:8080/"), "http://pi.local:8080")
        XCTAssertNil(Settings.normalize("  "))
        XCTAssertNil(Settings.normalize("ftp://x"))
    }

    func testOddAttributesDontBreakATile() throws {
        let t = Tile(j: try json(#"{"entity":"light.a","name":"A","room":"R","state":"on","attributes":{"brightness":150,"hs_color":null,"supported_color_modes":["xy"],"effect_list":[null,"off","fire"]}}"#))
        XCTAssertEqual(t.label(), "On · 59%")
        XCTAssertTrue(t.canColour)
        XCTAssertNil(t.hs)
        XCTAssertEqual(t.effects, ["fire"])
    }

    func testGroupedBlinds() throws {
        let t = Tile(j: try json(#"{"entity":"cover.l","name":"Blinds","state":"open","attributes":{},"count":{"of":2,"live":2,"on":1},"parts":[{"entity":"cover.l","name":"Living room blinds left","state":"open","position":40},{"entity":"cover.r","name":"Living room blinds right","state":"closed","position":null}]}"#))
        XCTAssertEqual(t.blinds.map(\.name), ["Left", "Right"])
        XCTAssertEqual(t.blinds.map(\.position), [40, 0])
        XCTAssertEqual(t.label(), "Open · 1 of 2")
    }

    func testWasher() throws {
        let now = Fmt.date("2026-12-28T20:00:00Z")!
        var t = Tile(j: try json(#"{"kind":"appliance","entity":"sensor.w","state":"running","attributes":{},"remaining":{"state":"2026-12-28T20:30:00Z"},"total":{"state":"60","unit":"min"},"controls":{"remoteStart":false}}"#))
        var a = Appliance(t, now: now)
        XCTAssertTrue(a.isRunning && a.isExact)
        XCTAssertEqual(a.fraction!, 0.5, accuracy: 0.001)
        XCTAssertEqual(a.controls, [])

        t.state = "power_off"
        t.j["finished"] = ["at": "2026-12-28T19:30:00Z"]
        a = Appliance(t, now: now)
        XCTAssertEqual(a.label, "Finished at 20:30")
        XCTAssertFalse(Appliance(t, now: now.addingTimeInterval(3600)).isDone)
        XCTAssertEqual(Appliance.minutes(["state": "1:05:00"]), 65)
        XCTAssertEqual(Appliance.minutes(["state": "2", "unit": "h"]), 120)
        XCTAssertNil(Appliance.minutes(["state": "unknown"]))
    }

    private func boat(_ line: String, _ to: String, _ minutes: Double, _ now: Date, cancelled: Bool = false) -> JSON {
        let at = ISO8601DateFormatter().string(from: now.addingTimeInterval(minutes * 60))
        return ["line": .string(line), "destination": .string(to), "expected": .string(at), "planned": .string(at), "cancelled": .bool(cancelled)]
    }

    func testCentraalComesFirst() {
        let now = Fmt.date("2026-12-28T20:00:00Z")!
        let f = Ferries(["departures": [boat("F7", "Pontsteiger", 3, now), boat("F4", "Centraal Station", 9, now, cancelled: true), boat("F4", "Centraal Station", 24, now), boat("F7", "Pontsteiger", -5, now)]])
        let lines = f.lines(now: now)
        XCTAssertEqual(lines.map(\.line), ["F4", "F7"])
        XCTAssertEqual(lines[0].upcoming(now).count, 1)
        XCTAssertEqual(lines[1].boats.count, 1)
    }

    func testLastBoatOnlyWhenCertain() {
        let now = Fmt.date("2026-12-28T22:00:00Z")! // 23:00 in Amsterdam
        XCTAssertNil(Ferries(["departures": [boat("F4", "C", 10, now), boat("F4", "C", 40, now)]]).lastBoat("F4", "C", now: now))
        let sure = Ferries(["departures": [boat("F4", "C", 10, now), boat("F4", "C", 40, now), boat("F7", "P", 90, now)]])
        XCTAssertEqual(sure.lastBoat("F4", "C", now: now)?.expected, now.addingTimeInterval(2400))
        // after midnight is still tonight
        XCTAssertEqual(Ferries.nightEnd(Fmt.date("2026-12-28T23:30:00Z")!), Ferries.nightEnd(now))
    }

    func testRain() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func w(_ mm: [Double]) -> Weather.RainSummary {
            let iso = ISO8601DateFormatter()
            return Weather(["rain": ["stepMinutes": 5, "points": .array(mm.enumerated().map { ["time": .string(iso.string(from: now.addingTimeInterval(Double($0.offset) * 300))), "mmh": .number($0.element)] })]]).rainSummary(now)
        }
        XCTAssertEqual(w([0, 0, 0]).text, "Dry for the next 2 hours")
        XCTAssertTrue(w([0, 0, 2]).text.hasPrefix("Rain in ~10 min"))
        XCTAssertTrue(w([2, 0, 0]).text.hasPrefix("Raining now · dry in ~5 min"))
        XCTAssertEqual(w([]).text, "Rain forecast out of date")
    }

    func testSpeakersInOneGroupShareACard() throws {
        let p = try json(#"[{"entity":"a","state":"playing","title":"T","group":["a","b"]},{"entity":"b","state":"playing","title":"T","group":["a","b"]},{"entity":"c","state":"idle"}]"#).list.map(Player.init)
        XCTAssertEqual(p.nowPlaying.map { $0.map(\.entity) }, [["a", "b"]])
        XCTAssertEqual(p[2].status(in: p, labels: nil), "Idle")
    }

    func testCalendarLists() throws {
        func event(_ title: String, _ start: String, _ end: String) -> JSON {
            ["title": .string(title), "allDay": .bool(!start.contains("T")), "start": .string(start), "end": .string(end)]
        }
        let trip = event("Trip", "2026-12-27", "2026-12-30"), dinner = event("Dinner", "2026-12-31T19:00:00+01:00", "2027-01-01T00:00:00+01:00")
        let a = CalendarView.parse([dinner, trip, dinner]), b = CalendarView.parse([dinner, event("Yoga", "2027-02-02T19:00:00+01:00", "2027-02-02T20:00:00+01:00")])
        let all = CalendarView.merge([a, b])
        // overlapping answers add nothing twice, but two events that are alike in one answer both stay
        XCTAssertEqual(all.map(\.title), ["Trip", "Dinner", "Dinner", "Yoga"])
        XCTAssertEqual(all[0].last, "2026-12-29")
        XCTAssertEqual(all[1].last, "2026-12-31")

        let days = CalendarView.days(all, from: "2026-12-28", to: "2027-02-01")
        XCTAssertEqual(days.map(\.day), ["2026-12-28", "2026-12-31"])
        XCTAssertEqual(days[0].events.map(\.title), ["Trip"])
        XCTAssertEqual(CalendarView.days(all, from: "2026-12-30", to: "2027-03-01", max: 2).map(\.day), ["2026-12-30", "2026-12-31"])
        XCTAssertEqual(CalendarView.days([], from: "2026-12-30", to: "2027-03-01").count, 1)
    }
}
