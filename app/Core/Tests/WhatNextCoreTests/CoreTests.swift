import XCTest
@testable import WhatNextCore

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../shared/fixtures").standardized

func temporaryLibrary() throws -> Library {
    try Library(url: FileManager.default.temporaryDirectory.appendingPathComponent("whatnext-\(UUID().uuidString)/library.sqlite"))
}

final class CoreTests: XCTestCase {
    func testDayMatchesCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        for number in stride(from: -140_000, to: 200_000, by: 37) { // From 1586: Foundation uses the Julian calendar before 1582.
            let date = Date(timeIntervalSince1970: Double(number) * 86400)
            let day = Day(number: number)
            XCTAssertEqual(Day(date, calendar: calendar), day)
            let c = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
            XCTAssertEqual([day.components.year, day.components.month, day.components.day], [c.year, c.month, c.day])
            XCTAssertEqual(day.weekday, (c.weekday! + 5) % 7 + 1)
        }
        XCTAssertNil(Day("2027-02-29"))
        XCTAssertNil(Day("2027-2-9"))
        XCTAssertEqual(Day("2028-02-29")?.description, "2028-02-29")
    }

    func testRecurrenceFixtures() throws {
        struct Case: Decodable { var name: String; var rule: RepeatRule; var anchor: Day; var completed: Day; var next: Day }
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: fixtures.appendingPathComponent("recurrence.json")))
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases { XCTAssertEqual(c.rule.next(after: c.anchor, completed: c.completed), c.next, c.name) }
    }

    func testListFixtures() throws {
        struct Entry: Decodable { var id: String; var kind: Kind; var fields: [String: JSONValue] }
        struct Fixture: Decodable { var today: Day; var items: [Entry]; var expected: [String: [String]] }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: fixtures.appendingPathComponent("lists.json")))
        let library = try temporaryLibrary()
        try library.save(fixture.items.map { Item(kind: $0.kind, id: $0.id, fields: $0.fields) })
        let snapshot = Snapshot(try library.live(), today: fixture.today)
        for (name, expected) in fixture.expected {
            let actual = name == "logbook" ? try library.logbook() : snapshot.list(ListKind(rawValue: name)!)
            XCTAssertEqual(actual.map(\.id), expected, name)
        }
        XCTAssertEqual(try library.trash().map(\.id).sorted(), ["proj-trashed", "todo-trashed"])
    }

    func testDerivedIDMatchesServer() {
        // php -r 'require "server/src/bootstrap.php"; echo Store::derivedId("abc", "next");'
        XCTAssertEqual(Item.derivedID("abc", "next"), "0c45059e-c1cb-8ddf-bc25-e54cd0e5eea9")
        XCTAssertEqual(SHA256.hash(Array(String(repeating: "a", count: 119).utf8)).prefix(4), [0x31, 0xeb, 0xa5, 0x1c])
        XCTAssertEqual(SHA256.hash([]).prefix(4), [0xe3, 0xb0, 0xc4, 0x42])
    }

    func testFieldsRoundTripAndKeepUnknown() {
        var item = Item(.todo, title: "Café ☕️")
        item.deadline = Day("2027-01-31")
        item.rule = RepeatRule(unit: .week, every: 2, weekdays: [1, 5])
        item.position = 1536.5
        var fields = item.fields
        fields["fromTheFuture"] = .object(["x": .int(1)])
        let copy = Item(kind: .todo, id: item.id, fields: fields)
        XCTAssertEqual(copy.rule, item.rule)
        XCTAssertEqual(copy.fields, fields)
        XCTAssertNil(Item(.area).fields["deadline"])
    }

    func testSaveMarksOnlyChangedFields() throws {
        let library = try temporaryLibrary()
        var item = Item(.todo, title: "One")
        try library.save([item])
        try library.merge(sent: library.pendingChanges(), incoming: [], position: .init(epoch: "e", cursor: 1))
        XCTAssertEqual(try library.pendingChanges(), [])
        item.title = "Two"
        try library.save([item])
        XCTAssertEqual(try library.pendingChanges().map { $0.fields }, [["title": .string("Two")]])
        try library.save([item])
        XCTAssertEqual(try library.pendingChanges().count, 1)
    }

    func testEditDuringRequestIsStillSent() throws {
        let library = try temporaryLibrary()
        var item = Item(.todo, title: "One")
        try library.save([item])
        let sent = try library.pendingChanges()
        item.title = "Two"
        try library.save([item])
        try library.merge(sent: sent, incoming: sent, position: .init(epoch: "e", cursor: 1))
        XCTAssertEqual(try library.item(item.id)?.title, "Two")
        XCTAssertEqual(try library.pendingChanges().map { $0.fields }, [["title": .string("Two")]])
    }

    func testUndoKeepsLaterEdits() throws {
        let library = try temporaryLibrary()
        var item = Item(.todo, title: "One")
        let created = try library.save([item])
        let original = item
        item.title = "Two"
        let before = try library.save([item])
        XCTAssertEqual(before, [original])
        let after = [item]
        item.notes = "From elsewhere"
        try library.save([item])
        let (_, redo) = try library.undo(before: before, after: after)
        XCTAssertEqual(try library.item(item.id)?.title, "One")
        XCTAssertEqual(try library.item(item.id)?.notes, "From elsewhere")
        _ = try library.undo(before: redo.before, after: redo.after)
        XCTAssertEqual(try library.item(item.id)?.title, "Two")
        let (_, recreate) = try library.undo(before: created, after: [original])
        XCTAssertNil(try library.item(item.id))
        _ = try library.undo(before: recreate.before, after: recreate.after)
        XCTAssertEqual(try library.item(item.id)?.title, "Two")
    }

    func testRepeatingToDo() throws {
        let library = try temporaryLibrary()
        let today = Day("2027-01-15")!
        var item = Item(.todo, title: "Rent")
        item.start = .anytime
        item.startDate = today
        item.deadline = today + 2
        item.rule = RepeatRule(unit: .month, day: 15)
        var line = Item(.checklist, title: "Transfer")
        line.todo = item.id
        line.done = true
        try library.save([item, line])
        func snapshot() throws -> Snapshot { Snapshot(try library.live(), today: today) }
        let lookup = { (id: String) in try? library.item(id) }
        for _ in 0..<2 { // Completing, reopening and completing again must not pile up copies.
            try library.save(snapshot().settingStatus(.completed, of: library.item(item.id)!, lookup: lookup))
            let next = try snapshot().list(.upcoming)
            XCTAssertEqual(next.map(\.startDate), [Day("2027-02-15")])
            XCTAssertEqual(next.first?.deadline, Day("2027-02-17"))
            XCTAssertEqual(try snapshot().checklist(of: next[0].id).map(\.done), [false])
            try library.save(snapshot().settingStatus(.open, of: library.item(item.id)!, lookup: lookup))
            XCTAssertEqual(try snapshot().list(.upcoming), [])
        }
    }

    func testNextInToday() {
        let today = Day.today
        func todo(_ title: String, _ position: Double, evening: Bool = false, done: Bool = false) -> Item {
            var item = Item(.todo, title: title)
            item.schedule(evening ? .evening(today) : .on(today))
            item.todayPosition = position
            if done { item.status = .completed }
            return item
        }
        var snapshot = Snapshot([todo("Later", 0, evening: true), todo("Second", 3), todo("", 1), todo("Done", 2, done: true)], today: today)
        XCTAssertEqual(snapshot.next?.title, "Second", "Done, unnamed or evening to-dos came first")
        snapshot.remove(snapshot.items.values.filter { $0.title == "Second" }.map(\.id))
        XCTAssertEqual(snapshot.next?.title, "Later")
        XCTAssertNil(Snapshot([], today: today).next)
    }

    func testReorder() {
        let list = (1...4).map { n -> Item in var i = Item(.todo, id: "item-\(n)"); i.position = Double(n); return i }
        func order(_ moved: [Item]) -> [String] {
            var all = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            moved.forEach { all[$0.id] = $0 }
            return all.values.sorted { $0.position < $1.position }.map { String($0.id.last!) }
        }
        XCTAssertEqual(order(Snapshot.reorder(list, moving: ["item-4"], before: "item-2", by: \.position)), ["1", "4", "2", "3"])
        XCTAssertEqual(order(Snapshot.reorder(list, moving: ["item-1", "item-3"], before: nil, by: \.position)), ["2", "4", "1", "3"])
        XCTAssertEqual(order(Snapshot.reorder(list, moving: ["item-3", "item-4"], before: "item-1", by: \.position)), ["3", "4", "1", "2"])
        let tied = list.map { item -> Item in var i = item; i.position = 5; return i }
        let fixed = Snapshot.reorder(tied, moving: ["item-4"], before: "item-2", by: \.position)
        XCTAssertEqual(fixed.sorted { $0.position < $1.position }.map(\.id), ["item-1", "item-4", "item-2", "item-3"])
    }

    func testDroppingOnTheSidebar() {
        let today = Day("2026-08-12")!
        var step = Item(.todo, id: "step"), idea = Item(.todo, id: "idea"), gone = Item(.todo, id: "gone")
        step.move(project: "p", heading: "h")
        step.schedule(.on(today + 3))
        step.reminder = "09:00"
        gone.trashed = true
        idea.schedule(.someday)
        var project = Item(.project, id: "p")
        project.move(area: "a")
        let snapshot = Snapshot([step, idea, project, Item(.area, id: "a"), Item(.heading, id: "h")], today: today)
        func drop(_ items: [Item], _ target: Destination) -> [String: Item] {
            Dictionary(uniqueKeysWithValues: snapshot.dropping(items, on: target).map { ($0.id, $0) })
        }

        let planned = drop([step, idea], .list(.today))
        XCTAssertEqual(planned["step"]?.startDate, today)
        XCTAssertEqual(planned["step"]?.reminder, "09:00", "The reminder moves along")
        XCTAssertEqual(planned["step"]?.project, "p", "It stays in its project")
        XCTAssertEqual(planned["idea"]?.start, .anytime)

        let unsorted = drop([step, idea, project], .list(.inbox))
        XCTAssertEqual(Set(unsorted.keys), ["step", "idea"], "The Inbox does not take projects")
        XCTAssertNil(unsorted["step"]?.project)
        XCTAssertNil(unsorted["step"]?.reminder)
        XCTAssertTrue(unsorted.values.allSatisfy(snapshot.isInbox))

        let moved = drop([idea, project, gone], .project("other"))
        XCTAssertEqual(Set(moved.keys), ["idea", "gone"], "A project does not take projects")
        XCTAssertEqual(moved["idea"]?.project, "other")
        XCTAssertEqual(moved["idea"]?.start, .someday)
        XCTAssertEqual(moved["gone"]?.trashed, false, "Out of the Trash")
        XCTAssertEqual(moved["gone"]?.start, .anytime)

        XCTAssertEqual(drop([step, project], .area("b")).mapValues(\.area), ["step": "b", "p": "b"])
        XCTAssertNil(drop([step], .area("b"))["step"]?.project)
        XCTAssertEqual(drop([project], .area("a")), [:], "Already there")
        XCTAssertEqual(drop([idea], .tag("t")), [:])
    }

    func testDateParser() {
        let friday = Day("2027-01-15")!
        let cases: [String: String?] = [
            "today": "2027-01-15", "tom": "2027-01-16", "Fri": "2027-01-22", "sat": "2027-01-16", "thursday": "2027-01-21",
            "next week": "2027-01-18", "next tue": "2027-01-19", "in 3 days": "2027-01-18", "2 weeks": "2027-01-29", "a month": "2027-02-15",
            "aug 14": "2027-08-14", "14 Aug": "2027-08-14", "jan 3": "2028-01-03", "Jan 3rd, 2030": "2030-01-03", "feb 29": "2028-02-29",
            "2027-03-01": "2027-03-01", "feb 30": nil, "xyz": nil, "": nil, "in": nil, "5": nil,
        ]
        for (text, expected) in cases { XCTAssertEqual(DateParser.parse(text, today: friday)?.description, expected, text) }
    }

    func testContentsForEmptyingTheTrash() throws {
        let library = try Library(url: FileManager.default.temporaryDirectory.appendingPathComponent("whatnext-\(UUID().uuidString)/library.sqlite"))
        var project = Item(.project, title: "P"), heading = Item(.heading, title: "H"), done = Item(.todo, title: "Done"), line = Item(.checklist, title: "Line")
        project.trashed = true
        heading.project = project.id
        done.project = project.id
        done.status = .completed
        line.todo = done.id
        let other = Item(.todo, title: "Elsewhere")
        _ = try library.save([project, heading, done, line, other])
        let contents = try library.contents(of: library.trash()).map(\.id)
        XCTAssertEqual(contents.count, 4)
        XCTAssertEqual(Set(contents), [project.id, heading.id, done.id, line.id])
    }

    func testAddresses() {
        XCTAssertEqual(Connection.normalize(" todo.example.com/ ")?.absoluteString, "https://todo.example.com")
        XCTAssertNil(Connection.normalize("http://todo.example.com"))
        XCTAssertNotNil(Connection.normalize("http://localhost:8080"))
        XCTAssertNil(Connection.normalize(""))
    }
}
