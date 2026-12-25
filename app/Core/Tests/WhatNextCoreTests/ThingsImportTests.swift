import XCTest
@testable import WhatNextCore

/// Reads a small database with the parts of Things' schema that the import uses.
final class ThingsImportTests: XCTestCase {
    private var root: URL!
    private var folder: URL { root.appendingPathComponent("ThingsData-TEST/Things Database.thingsdatabase") }
    private var library: Library!
    private var things: Database!
    private let today = Day("2026-12-24")!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("things-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        library = try temporaryLibrary()
        things = try Database(url: folder.appendingPathComponent("main.sqlite"))
        try things.run("""
            CREATE TABLE TMTask (uuid TEXT PRIMARY KEY, type INTEGER, status INTEGER, trashed INTEGER, title TEXT, notes TEXT, start INTEGER,
                startDate INTEGER, startBucket INTEGER, reminderTime INTEGER, deadline INTEGER, "index" INTEGER, todayIndex INTEGER, area TEXT,
                project TEXT, heading TEXT, creationDate REAL, stopDate REAL, rt1_repeatingTemplate TEXT, rt1_recurrenceRule BLOB,
                rt1_instanceCreationPaused INTEGER, rt1_nextInstanceStartDate INTEGER)
            """)
        try things.run("CREATE TABLE TMArea (uuid TEXT PRIMARY KEY, title TEXT, \"index\" INTEGER)")
        try things.run("CREATE TABLE TMTag (uuid TEXT PRIMARY KEY, title TEXT, parent TEXT, \"index\" INTEGER)")
        try things.run("CREATE TABLE TMTaskTag (tasks TEXT, tags TEXT)")
        try things.run("CREATE TABLE TMAreaTag (areas TEXT, tags TEXT)")
        try things.run("CREATE TABLE TMChecklistItem (uuid TEXT PRIMARY KEY, title TEXT, status INTEGER, \"index\" INTEGER, task TEXT)")
    }

    override func tearDown() {
        things = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func pack(_ day: String) -> Int {
        let c = Day(day)!.components
        return c.year << 16 | c.month << 12 | c.day << 7
    }

    private func task(_ id: String, _ values: [String: Database.Value] = [:]) throws {
        var all: [String: Database.Value] = ["uuid": .text(id), "type": .int(0), "status": .int(0), "trashed": .int(0), "title": .text(id), "start": .int(1),
                                             "index": .int(0), "todayIndex": .int(0), "creationDate": .int(1_700_000_000)]
        all.merge(values) { $1 }
        let names = all.keys.sorted()
        try things.run("INSERT INTO TMTask (\(names.map { "\"\($0)\"" }.joined(separator: ", "))) VALUES (\(names.map { _ in "?" }.joined(separator: ", ")))",
                       names.map { all[$0]! })
    }

    private func rule(_ unit: Int, _ days: String, every: Int = 1, after: Bool = false, offset: Int = 0, end: Int = 64_092_211_200) -> Database.Value {
        .text("""
            <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>fu</key><integer>\(unit)</integer><key>fa</key><integer>\(every)</integer>\
            <key>tp</key><integer>\(after ? 1 : 0)</integer><key>ts</key><integer>\(offset)</integer><key>rc</key><integer>0</integer>\
            <key>ed</key><real>\(end)</real><key>of</key><array>\(days)</array></dict></plist>
            """)
    }

    private func day(_ key: String, _ value: Int) -> String { "<dict><key>\(key)</key><integer>\(value)</integer></dict>" }

    private func read(_ url: URL? = nil, completed: Bool = true) throws -> ThingsImport {
        try ThingsImport(from: url ?? folder, into: library, includeCompleted: completed, today: today)
    }

    private func id(_ things: String) -> String { Item.derivedID("things", things) }

    private func only(_ title: String, in found: ThingsImport) throws -> Item {
        let matches = found.items.filter { $0.title == title }
        XCTAssertEqual(matches.count, 1, title)
        return try XCTUnwrap(matches.first)
    }

    func testListsDatesAndStructure() throws {
        try things.run("INSERT INTO TMArea VALUES ('area', 'Home', 0)")
        try things.run("INSERT INTO TMTag VALUES ('tag', 'Errand', NULL, 0), ('child', 'Shop', 'tag', 1)")
        try things.run("INSERT INTO TMTaskTag VALUES ('today', 'child')")
        try things.run("INSERT INTO TMAreaTag VALUES ('area', 'tag')")
        try task("project", ["type": .int(1), "area": .text("area")])
        try task("heading", ["type": .int(2), "project": .text("project")])
        try task("inbox", ["start": .int(0), "index": .int(5)])
        try task("inbox-first", ["start": .int(0), "index": .int(-5)])
        try task("today", ["startDate": .int(pack("2026-12-24")), "startBucket": .int(1), "reminderTime": .int(19 << 26 | 5 << 20), "notes": .text("Café ☕️")])
        try task("later", ["start": .int(2), "startDate": .int(pack("2027-02-28")), "deadline": .int(pack("2027-03-01"))])
        try task("someday", ["start": .int(2)])
        try task("under", ["heading": .text("heading")])
        try task("loose", ["area": .text("area")])
        try task("done", ["status": .int(3), "stopDate": .int(1_700_000_100), "project": .text("project")])
        try task("canceled", ["status": .int(2), "stopDate": .int(1_700_000_200)])
        try things.run("INSERT INTO TMChecklistItem VALUES ('b', 'Second', 0, 2, 'today'), ('a', 'First', 3, 1, 'today')")

        // A folder around the database works too.
        let found = try read(root)
        XCTAssertEqual([found.openTodos, found.completedTodos, found.count(.project), found.count(.area), found.count(.tag)], [7, 2, 1, 1, 2])
        XCTAssertFalse(found.mayMissRecent)
        try library.save(found.items)
        let here = Snapshot(try library.live(), today: today)
        XCTAssertEqual(here.list(.inbox).map(\.title), ["inbox-first", "inbox"])
        XCTAssertEqual(here.evening.map(\.title), ["today"])
        XCTAssertEqual(here.list(.upcoming).map(\.title), ["later"])
        XCTAssertEqual(here.list(.someday).map(\.title), ["someday"])
        XCTAssertEqual(here.todos(in: id("project")).map(\.heading), [id("heading")])
        XCTAssertEqual(here.looseTodos(in: id("area")).map(\.title), ["loose"])
        XCTAssertEqual(here[id("project")]?.area, id("area"))
        XCTAssertEqual(here[id("child")]?.parent, id("tag"))
        XCTAssertEqual(here[id("area")]?.tags, [id("tag")])
        let item = try XCTUnwrap(here[id("today")])
        XCTAssertEqual([item.reminder, item.notes, item.tags.first], ["19:05", "Café ☕️", id("child")])
        XCTAssertEqual(item.created, 1_700_000_000_000)
        XCTAssertEqual(here.checklist(of: item.id).map(\.title), ["First", "Second"])
        XCTAssertEqual(here.checklist(of: item.id).map(\.done), [true, false])
        XCTAssertEqual(here[id("later")]?.deadline, Day("2027-03-01"))
        XCTAssertEqual(try library.logbook().map(\.title), ["canceled", "done"])
        XCTAssertEqual(try library.logged(in: id("project")).first?.completed, 1_700_000_100_000)
    }

    func testTrashStaysBehindAndCompletedIsOptional() throws {
        try task("gone", ["trashed": .int(1)])
        try task("gone-project", ["type": .int(1), "trashed": .int(1)])
        try task("gone-heading", ["type": .int(2), "project": .text("gone-project")])
        try task("inside", ["project": .text("gone-project")])
        try task("inside-heading", ["heading": .text("gone-heading")])
        try task("done-project", ["type": .int(1), "status": .int(3), "stopDate": .int(1_700_000_000)])
        try task("open")
        XCTAssertEqual(try read().items.map(\.title).sorted(), ["done-project", "open"])
        XCTAssertEqual(try read(completed: false).items.map(\.title), ["open"])
    }

    func testImportingAgainAddsOnlyWhatIsNew() throws {
        try library.save([Item(.tag, id: "existing-tag", title: "errand")])
        try things.run("INSERT INTO TMTag VALUES ('tag', 'Errand', NULL, 0)")
        try things.run("INSERT INTO TMTaskTag VALUES ('one', 'tag')")
        try things.run("INSERT INTO TMChecklistItem VALUES ('line', 'Line', 0, 0, 'one')")
        try task("one")
        let first = try read()
        XCTAssertEqual(try only("one", in: first).tags, ["existing-tag"])
        let before = try library.save(first.items)
        var edited = try XCTUnwrap(try library.item(id("one")))
        edited.title = "Renamed here"
        try library.save([edited])

        try task("two")
        let second = try read()
        XCTAssertEqual(second.items.map(\.title), ["two"])
        XCTAssertEqual(second.alreadyHere, 1)
        try library.save(second.items)
        XCTAssertEqual(try library.item(id("one"))?.title, "Renamed here")

        // After an undo, everything can be imported again.
        _ = try library.undo(before: before, after: first.items)
        XCTAssertEqual(try read().items.map(\.title).sorted(), ["Line", "one"])
    }

    func testOpenCopyCarriesTheRule() throws {
        // On the 28th, starting two days before
        try task("rent", ["start": .int(2), "deadline": .int(4001 << 16 | 1 << 12 | 1 << 7), "rt1_recurrenceRule": rule(8, day("dy", 27), offset: -2),
                          "rt1_nextInstanceStartDate": .int(pack("2027-01-26"))])
        try task("rent-december", ["title": .text("December"), "rt1_repeatingTemplate": .text("rent"), "startDate": .int(pack("2026-12-26")),
                                   "deadline": .int(pack("2026-12-28"))])
        try task("rent-november", ["title": .text("November"), "rt1_repeatingTemplate": .text("rent"), "status": .int(3), "stopDate": .int(1_700_000_000)])
        let found = try read()
        XCTAssertEqual(found.items.map(\.title).sorted(), ["December", "November"])
        let december = try only("December", in: found)
        XCTAssertEqual(december.id, id("rent"))
        XCTAssertNil(try only("November", in: found).rule)
        try library.save(found.items)

        let changed = Snapshot(try library.live(), today: Day("2026-12-28")!).settingStatus(.completed, of: december) { try? self.library.item($0) }
        let next = try XCTUnwrap(changed.last)
        XCTAssertEqual([next.startDate, next.deadline], [Day("2027-01-26"), Day("2027-01-28")])

        // Things has moved on to its next copy, which must not become a second series.
        try things.run("UPDATE TMTask SET status = 3, stopDate = 1700000300 WHERE uuid = 'rent-december'")
        try task("rent-january", ["title": .text("January"), "rt1_repeatingTemplate": .text("rent"), "startDate": .int(pack("2027-01-26"))])
        XCTAssertEqual(try read().items.map(\.title), ["December"]) // As completed, for the Logbook
    }

    func testOpenCopyWithOnlyADeadline() throws {
        try task("bill", ["start": .int(2), "rt1_recurrenceRule": rule(8, day("dy", 30), offset: -2)])
        try task("copy", ["rt1_repeatingTemplate": .text("bill"), "deadline": .int(pack("2027-02-28"))])
        let copy = try only("copy", in: try read())
        XCTAssertEqual(copy.rule?.day, 31)
        XCTAssertEqual(copy.rule?.next(after: copy.deadline!, completed: today), Day("2027-03-31"))
    }

    func testTemplateWithoutOpenCopy() throws {
        try task("gym", ["start": .int(2), "rt1_recurrenceRule": rule(256, day("wd", 0) + day("wd", 2)), "rt1_nextInstanceStartDate": .int(pack("2026-12-27"))])
        try task("tax", ["start": .int(2), "deadline": .int(4001 << 16 | 1 << 12 | 1 << 7), "rt1_nextInstanceStartDate": .int(pack("2027-01-02")),
                         "rt1_recurrenceRule": rule(256, day("wd", 1), offset: -2)])
        try task("filter", ["start": .int(2), "rt1_recurrenceRule": rule(16, "", every: 90, after: true), "rt1_nextInstanceStartDate": .int(pack("2027-03-01"))])
        try task("paused", ["start": .int(2), "rt1_recurrenceRule": rule(16, ""), "rt1_instanceCreationPaused": .int(1)])
        let found = try read()
        let gym = try only("gym", in: found)
        XCTAssertEqual(gym.startDate, Day("2026-12-27"))
        XCTAssertEqual(gym.rule, RepeatRule(unit: .week, weekdays: [2, 7]))
        // Due on Mondays, so it starts on Saturdays.
        let tax = try only("tax", in: found)
        XCTAssertEqual([tax.startDate, tax.deadline], [Day("2027-01-02"), Day("2027-01-04")])
        XCTAssertEqual(tax.rule?.weekdays, [6])
        XCTAssertEqual(try only("filter", in: found).rule, RepeatRule(unit: .day, every: 90, mode: .completion))
        let paused = try only("paused", in: found)
        XCTAssertEqual(paused.start, .someday)
        XCTAssertNil(paused.startDate)
        XCTAssertEqual(found.simplified, [])
    }

    func testRepeatsThatDoNotFit() throws {
        let next: [String: Database.Value] = ["start": .int(2), "rt1_nextInstanceStartDate": .int(pack("2027-01-12"))]
        try task("second-tuesday", next.merging(["rt1_recurrenceRule": rule(8, "<dict><key>wd</key><integer>2</integer><key>wdo</key><integer>2</integer></dict>")]) { $1 })
        try task("ended", next.merging(["rt1_recurrenceRule": rule(16, "", end: 1_700_000_000)]) { $1 })
        try task("last-day", next.merging(["rt1_recurrenceRule": rule(8, day("dy", -1))]) { $1 })
        try task("trip", next.merging(["type": .int(1), "rt1_recurrenceRule": rule(4, day("dy", 0))]) { $1 })
        try task("pack", ["project": .text("trip")])
        let found = try read()
        XCTAssertEqual(found.simplified.sorted(), ["ended", "second-tuesday", "trip"])
        XCTAssertEqual(try only("second-tuesday", in: found).rule, RepeatRule(unit: .month))
        XCTAssertNil(try only("ended", in: found).rule)
        XCTAssertEqual(try only("last-day", in: found).rule?.day, 31)
        XCTAssertEqual(try only("pack", in: found).project, id("trip"))
    }

    func testChoosingFiles() throws {
        try task("one")
        // Still in the log beside the file, as while Things is running
        XCTAssertEqual(try read(folder.appendingPathComponent("main.sqlite")).items.count, 1)
        let other = root.appendingPathComponent("notes.txt")
        try Data("Not a database, but long enough to look like one could start here.".utf8).write(to: other)
        XCTAssertThrowsError(try read(other)) { XCTAssertEqual($0.localizedDescription, "That is not a Things database.") }
        XCTAssertThrowsError(try read(folder.deletingLastPathComponent().appendingPathComponent("nowhere")))
        let empty = root.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertThrowsError(try read(empty)) { XCTAssertTrue($0.localizedDescription.hasPrefix("There is no Things database")) }
    }

    func testLongTextIsCutToWhatTheServerAccepts() throws {
        try task("long", ["title": .text(String(repeating: "é", count: 3000))])
        XCTAssertEqual(try read().items.first?.title.utf8.count, 4000)
    }
}
