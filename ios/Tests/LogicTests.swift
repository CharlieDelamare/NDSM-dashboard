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

    func testLooks() throws {
        var t = Tile(j: try json(#"{"entity":"light.f","name":"F","state":"on","scenes":[{"id":"scene.tokyo","name":"Tokyo"}],"attributes":{"effect":"prism","effect_list":["off","prism","sunrise","sparkle"]}}"#))
        XCTAssertEqual(t.looks.map(\.name), ["Tokyo", "Prism", "Sparkle"])
        XCTAssertEqual(t.looks.filter(\.isActive).map(\.id), ["prism"])
        t.j["pendingLook"] = "scene.tokyo" // just tapped: shown before the light reports back
        XCTAssertEqual(t.looks.filter(\.isActive).map(\.id), ["scene.tokyo"])
        t.state = "off"
        XCTAssertTrue(t.looks.allSatisfy { !$0.isActive })
        // a scene named after an effect replaces it, and is on while it runs
        let e = Tile(j: try json(#"{"entity":"light.f","name":"F","state":"on","scenes":[{"id":"scene.e","name":"Enchant"}],"attributes":{"effect":"enchant","effect_list":["off","enchant","prism"]}}"#))
        XCTAssertEqual(e.looks.map(\.id), ["scene.e", "prism"])
        XCTAssertEqual(e.looks.filter(\.isActive).map(\.id), ["scene.e"])
        XCTAssertEqual(Tile(j: ["entity": "switch.a", "state": "on"]).looks, [])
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

    func testLargeRoomWidgetAlwaysFits() {
        func grid(_ n: Int, _ height: CGFloat, columns: Int = 2) -> RoomGrid { RoomGrid(count: n, columns: columns, height: height) }
        XCTAssertFalse(grid(6, 200).inLine)
        XCTAssertEqual(grid(7, 200).columns, 2) // a fourth row fits once the icons are beside the names
        XCTAssertTrue(grid(7, 200).inLine)
        XCTAssertEqual(grid(9, 200).columns, 3)
        for columns in [2, 4] {
            for height in stride(from: CGFloat(100), through: 320, by: 5) {
                for n in 1...30 {
                    let g = grid(n, height, columns: columns), cells = g.shown + (g.hidden > 0 ? 1 : 0)
                    let rows = CGFloat((cells + g.columns - 1) / g.columns)
                    XCTAssertEqual(g.shown + g.hidden, n)
                    XCTAssertNotEqual(g.hidden, 1) // "+1 more" would take the place of that one
                    XCTAssertLessThanOrEqual(rows * (g.inLine ? 38 : 60) + (rows - 1) * 7, height)
                }
            }
        }
    }

    func testFloorPlan() throws {
        let j = try json(#"{"size":[1000,600],"rooms":[{"name":"Living room","room":"Living room","points":[[0,0],[500,0],[500,600],[0,600]]},{"name":"Bedroom","room":"Bedroom","label":[800,100],"points":[[500,0],[1000,0],[1000,300],[500,300]]},{"name":"Balcony","outside":true,"points":[[500,300],[1000,300],[1000,600]]}],"windows":[[0,0,0,100]],"doors":[],"fixtures":[[10,10,50,20]],"items":{"light.a":[250,300],"light.b":null}}"#)
        var plan = try XCTUnwrap(FloorPlan(j))
        XCTAssertEqual(FloorPlan(plan.json), plan) // nothing is lost on the way back
        XCTAssertEqual(plan.json["items"].dict["light.b"], .null)
        XCTAssertNil(FloorPlan(.null))

        func tile(_ e: String, _ room: String) -> Tile { Tile(j: ["entity": .string(e), "name": .string(e), "room": .string(room), "state": "on"]) }
        let tiles = [tile("light.a", "Living room"), tile("light.b", "Bedroom"), tile("light.c", "Bedroom"), tile("light.d", "Attic")]
        let (at, rest) = plan.places(tiles, turned: false, scale: 1)
        XCTAssertEqual(at["light.a"], CGPoint(x: 250, y: 300))
        XCTAssertEqual(at["light.c"], CGPoint(x: 800, y: 175)) // under the room's name
        XCTAssertEqual(rest.map(\.entity), ["light.b", "light.d"]) // taken off by hand, and no such room

        for area in [CGSize(width: 390, height: 700), CGSize(width: 1300, height: 900)] {
            let f = PlanFrame(plan: plan.size, area: area), p = f.plan(from: f.point(CGPoint(x: 120, y: 480)))
            XCTAssertEqual(p.x, 120, accuracy: 0.01)
            XCTAssertEqual(p.y, 480, accuracy: 0.01)
            XCTAssertLessThanOrEqual(f.size.width, area.width)
            XCTAssertLessThanOrEqual(f.size.height, area.height)
        }

        plan.assign(0, to: "Bedroom") // the two swap, and the lamp in the middle goes along
        XCTAssertEqual(plan.rooms.map(\.room), ["Bedroom", "Living room", nil])
        XCTAssertEqual(plan.items["light.a"], CGPoint(x: 750, y: 150))
        plan.move("light.a", to: nil)
        XCTAssertEqual(plan.removed, ["light.a", "light.b"])
    }

    func testLowFilamentSaysWhichSpool() throws {
        func detail(_ slot: String) throws -> String? {
            Appliance(Tile(j: try json(#"{"entity":"sensor.p","kind":"appliance","state":"running","printer":{"errors":[],"low":{"type":"PLA","remain":8,"slot":\#(slot)}}}"#))).warningDetail
        }
        XCTAssertEqual(try detail("2"), "8% left in slot 2")
        XCTAssertEqual(try detail(#""External""#), "8% left")
    }

    func testBuiltInAddressesComeAfterTypedOnes() {
        XCTAssertEqual(Settings.join([], builtIn: "home.example.ts.net 192.168.1.10"), ["https://home.example.ts.net", "http://192.168.1.10:8080"])
        XCTAssertEqual(Settings.join(["http://192.168.1.10:8080"], builtIn: "home.example.ts.net, 192.168.1.10"), ["http://192.168.1.10:8080", "https://home.example.ts.net"])
        XCTAssertEqual(Settings.join([], builtIn: ""), [])
    }

    func testWhicheverAddressAnswersIsUsed() async throws {
        let before = (API.session, API.patience)
        defer { (API.session, API.patience) = before }
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [FakeNetwork.self]
        API.session = URLSession(configuration: c)
        API.patience = 0.2
        func get(_ hosts: String...) async throws -> String { try await API.answer(hosts.map { "http://" + $0 }, "/x", body: nil, timeout: 60, isFresh: false).base }
        func post(_ hosts: String..., isFresh: Bool) async throws -> String {
            FakeNetwork.posts = []
            return try await API.answer(hosts.map { "http://" + $0 }, "/x", body: ["a": 1], timeout: 60, isFresh: isFresh).base
        }

        let start = Date()
        var base = try await get("silent", "works")
        XCTAssertEqual(base, "http://works") // no long wait for the one that doesn't answer
        XCTAssertLessThan(Date().timeIntervalSince(start), 30) // far under its timeout of 60, also on a slow machine
        base = try await get("gone", "works"); XCTAssertEqual(base, "http://works")
        base = try await get("stranger", "works"); XCTAssertEqual(base, "http://works") // another network's router
        base = try await get("works", "silent"); XCTAssertEqual(base, "http://works")
        do { _ = try await get("gone", "gone"); XCTFail("nothing answers") } catch { XCTAssertEqual(error as? DashboardError, .noAnswer) }
        do { _ = try await get("refuses", "works"); XCTFail("the dashboard said no") } catch { XCTAssertEqual((error as? DashboardError)?.message, "No") }

        // a command arrives once, wherever it goes
        base = try await post("silent", "works", isFresh: false)
        XCTAssertEqual(base, "http://works"); XCTAssertEqual(FakeNetwork.posts, ["works"])
        base = try await post("gone", "works", isFresh: true)
        XCTAssertEqual(base, "http://works"); XCTAssertEqual(FakeNetwork.posts.filter { $0 != "gone" }, ["works"])
        do { _ = try await post("drops", "works", isFresh: true); XCTFail("it may have arrived") } catch { XCTAssertEqual(FakeNetwork.posts, ["drops"]) }
    }
}

/// Answers by host name, without a network.
private final class FakeNetwork: URLProtocol {
    static var posts: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let host = request.url?.host ?? ""
        if request.httpMethod == "POST" { Self.posts.append(host) }
        switch host {
        case "silent": break
        case "gone": client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
        case "drops": client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case "stranger": reply(404, "<html>router</html>")
        case "refuses": reply(500, #"{"error":"No"}"#)
        default: reply(200, #"{"build":"1"}"#)
        }
    }
    private func reply(_ code: Int, _ text: String) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
