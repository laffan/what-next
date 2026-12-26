import XCTest
@testable import WhatNextCore

final class RowTests: XCTestCase {
    let today = Day("2027-01-15")!

    func make(_ kind: Kind, _ id: String, _ position: Double, _ edit: (inout Item) -> Void = { _ in }) -> Item {
        var item = Item(kind, id: id, title: id)
        item.position = position
        item.todayPosition = position
        if item.isTask { item.start = .anytime }
        edit(&item)
        return item
    }

    /// Drag, save, and read the rows again.
    func drag(_ snapshot: Snapshot, _ destination: Destination, from: Int, to: Int) -> [String] {
        var after = snapshot
        after.apply(snapshot.move(snapshot.rows(for: destination), from: [from], to: to, in: destination))
        return after.rows(for: destination).map(\.id)
    }

    func testProject() {
        let snapshot = Snapshot([
            make(.project, "p", 1), make(.heading, "h1", 1) { $0.project = "p" }, make(.heading, "h2", 2) { $0.project = "p" },
            make(.todo, "a", 1) { $0.project = "p" }, make(.todo, "b", 2) { $0.project = "p" },
            make(.todo, "c", 1) { $0.project = "p"; $0.heading = "h1" }, make(.todo, "d", 1) { $0.project = "p"; $0.heading = "h2" },
        ], today: today)
        let p = Destination.project("p")
        XCTAssertEqual(snapshot.rows(for: p).map(\.id), ["a", "b", "h1", "c", "h2", "d"])
        XCTAssertEqual(drag(snapshot, p, from: 0, to: 2), ["b", "a", "h1", "c", "h2", "d"])
        XCTAssertEqual(drag(snapshot, p, from: 0, to: 3), ["b", "h1", "a", "c", "h2", "d"])
        XCTAssertEqual(drag(snapshot, p, from: 0, to: 6), ["b", "h1", "c", "h2", "d", "a"])
        XCTAssertEqual(drag(snapshot, p, from: 5, to: 0), ["d", "a", "b", "h1", "c", "h2"])
        XCTAssertEqual(drag(snapshot, p, from: 4, to: 2), ["a", "b", "h2", "d", "h1", "c"])
        XCTAssertEqual(drag(snapshot, p, from: 2, to: 6), ["a", "b", "h2", "d", "h1", "c"])
    }

    func testTodayAndEvening() {
        let snapshot = Snapshot([
            make(.todo, "a", 1) { $0.startDate = self.today }, make(.project, "b", 2) { $0.startDate = self.today },
            make(.todo, "c", 3) { $0.startDate = self.today; $0.evening = true },
        ], today: today)
        let list = Destination.list(.today)
        XCTAssertEqual(snapshot.rows(for: list).map(\.id), ["a", "b", "evening", "c"])
        XCTAssertEqual(drag(snapshot, list, from: 0, to: 2), ["b", "a", "evening", "c"])
        XCTAssertEqual(drag(snapshot, list, from: 0, to: 4), ["b", "evening", "c", "a"])
        XCTAssertEqual(drag(snapshot, list, from: 3, to: 1), ["a", "c", "b"])
    }

    func testUpcoming() {
        let snapshot = Snapshot([
            make(.todo, "a", 1) { $0.startDate = self.today + 1; $0.reminder = "09:00" }, make(.todo, "b", 2) { $0.startDate = self.today + 20 },
            make(.todo, "c", 3) { $0.deadline = self.today + 21 },
        ], today: today)
        let list = Destination.list(.upcoming)
        XCTAssertEqual(snapshot.rows(for: list).map(\.id).suffix(3), ["month-2027-02-01", "b", "c"])
        let moved = snapshot.move(snapshot.rows(for: list), from: [1], to: 4, in: list)
        XCTAssertEqual(moved.map(\.startDate), [today + 3])
        XCTAssertEqual(moved.map(\.reminder), ["09:00"])
        XCTAssertEqual(snapshot.move(snapshot.rows(for: list), from: [1], to: 10, in: list), [])
    }

    func testAnytimeGroups() {
        let snapshot = Snapshot([
            make(.area, "area", 1), make(.project, "p", 1), make(.project, "q", 2) { $0.area = "area" },
            make(.todo, "a", 1), make(.todo, "b", 2) { $0.project = "p" }, make(.todo, "c", 3) { $0.area = "area" },
        ], today: today)
        let list = Destination.list(.anytime)
        XCTAssertEqual(snapshot.rows(for: list).map(\.id), ["a", "group-p", "b", "group-area", "c", "group-q"])
        XCTAssertEqual(drag(snapshot, list, from: 0, to: 6), ["group-p", "b", "group-area", "c", "group-q", "a"])
        XCTAssertEqual(drag(snapshot, list, from: 2, to: 0), ["b", "a", "group-p", "group-area", "c", "group-q"])
        XCTAssertEqual(snapshot.sidebar.map(\.id), ["p", "area", "q"])
        var after = snapshot
        after.apply(snapshot.moveInSidebar(from: [0], to: 3))
        XCTAssertEqual(after.sidebar.map(\.id), ["area", "q", "p"])
        after.apply(after.moveInSidebar(from: [1], to: 0))
        XCTAssertEqual(after.sidebar.map(\.id), ["q", "area", "p"])
    }

    func testNewTodoComesFirst() {
        let snapshot = Snapshot([
            make(.area, "area", 1), make(.project, "p", 1) { $0.area = "area" }, make(.heading, "h", 1) { $0.project = "p" },
            make(.todo, "in", 5) { $0.start = .inbox }, make(.todo, "now", 0) { $0.startDate = self.today }, make(.todo, "soon", 2) { $0.startDate = self.today + 1 },
            make(.todo, "a", 3) { $0.project = "p" }, make(.todo, "b", 4) { $0.project = "p"; $0.heading = "h" }, make(.todo, "c", 6) { $0.area = "area" },
            make(.todo, "later", 7) { $0.start = .someday },
        ], today: today)
        func rows(_ destination: Destination) -> [String] {
            var after = snapshot
            let new = snapshot.newTodo(in: destination)
            after.apply([new])
            return after.rows(for: destination).map { $0.id == new.id ? "new" : $0.id }
        }
        XCTAssertEqual(rows(.list(.inbox)), ["new", "in"])
        XCTAssertEqual(rows(.list(.today)), ["new", "now"])
        XCTAssertEqual(Array(rows(.list(.upcoming)).prefix(3)), ["day-2027-01-16", "new", "soon"])
        XCTAssertEqual(rows(.list(.anytime)).first, "new")
        XCTAssertEqual(rows(.list(.someday)), ["new", "later"])
        XCTAssertEqual(rows(.project("p")), ["new", "a", "h", "b"])
        XCTAssertEqual(rows(.area("area")), ["p", "new", "c"])
        XCTAssertGreaterThan(Snapshot().newTodo(in: .list(.inbox)).position, 0)
    }

    /// Drop a new to-do at a place in a list, save, and read the rows again.
    func drop(_ snapshot: Snapshot, _ destination: Destination, at target: Int) -> (rows: [String], item: Item) {
        var after = snapshot
        let rows = snapshot.rows(for: destination)
        let (item, moved) = snapshot.newTodo(in: destination, at: snapshot.landing(at: target, of: rows, in: destination)!, of: rows)
        after.apply(moved + [item])
        return (after.rows(for: destination).map { $0.id == item.id ? "new" : $0.id }, item)
    }

    func testDropNewTodo() {
        let snapshot = Snapshot([
            make(.area, "area", 1), make(.project, "p", 1) { $0.area = "area" }, make(.heading, "h", 1) { $0.project = "p" },
            make(.todo, "a", 1) { $0.project = "p" }, make(.todo, "b", 2) { $0.project = "p" }, make(.todo, "c", 3) { $0.project = "p"; $0.heading = "h" },
            make(.todo, "d", 4) { $0.area = "area" }, make(.todo, "e", 5) { $0.start = .inbox }, make(.todo, "f", 6) { $0.start = .inbox },
        ], today: today)
        XCTAssertEqual(drop(snapshot, .list(.inbox), at: 0).rows, ["new", "e", "f"])
        XCTAssertEqual(drop(snapshot, .list(.inbox), at: 1).rows, ["e", "new", "f"])
        XCTAssertEqual(drop(snapshot, .list(.inbox), at: 2).rows, ["e", "f", "new"])
        XCTAssertEqual(drop(snapshot, .list(.inbox), at: 1).item.start, .inbox)
        XCTAssertEqual(drop(Snapshot([], today: today), .list(.today), at: 0).rows, ["new"])

        XCTAssertEqual(drop(snapshot, .project("p"), at: 1).rows, ["a", "new", "b", "h", "c"])
        XCTAssertNil(drop(snapshot, .project("p"), at: 2).item.heading)
        XCTAssertEqual(drop(snapshot, .project("p"), at: 3).rows, ["a", "b", "h", "new", "c"])
        XCTAssertEqual(drop(snapshot, .project("p"), at: 3).item.heading, "h")

        XCTAssertEqual(drop(snapshot, .area("area"), at: 0).rows, ["p", "new", "d"], "Below the projects")
        XCTAssertEqual(drop(snapshot, .area("area"), at: 2).rows, ["p", "d", "new"])

        let anytime = Destination.list(.anytime)
        XCTAssertEqual(snapshot.rows(for: anytime).map(\.id), ["group-area", "d", "group-p", "a", "b", "c"])
        XCTAssertEqual(drop(snapshot, anytime, at: 4).rows, ["group-area", "d", "group-p", "a", "new", "b", "c"])
        XCTAssertEqual(drop(snapshot, anytime, at: 4).item.project, "p")
        XCTAssertEqual(drop(snapshot, anytime, at: 2).item.area, "area")
        XCTAssertNil(snapshot.landing(at: 0, of: [], in: .list(.logbook)))
    }

    func testDropNewTodoOnADay() {
        let snapshot = Snapshot([
            make(.todo, "now", 1) { $0.startDate = self.today }, make(.todo, "tonight", 2) { $0.startDate = self.today; $0.evening = true },
            make(.todo, "a", 3) { $0.startDate = self.today + 2 }, make(.todo, "b", 4) { $0.startDate = self.today + 20 }, make(.todo, "c", 5) { $0.startDate = self.today + 20 },
        ], today: today)
        XCTAssertEqual(drop(snapshot, .list(.today), at: 1).rows, ["now", "new", "evening", "tonight"])
        XCTAssertFalse(drop(snapshot, .list(.today), at: 1).item.evening)
        XCTAssertEqual(drop(snapshot, .list(.today), at: 3).rows, ["now", "evening", "tonight", "new"])
        XCTAssertTrue(drop(snapshot, .list(.today), at: 2).item.evening)

        let upcoming = Destination.list(.upcoming)
        let rows = snapshot.rows(for: upcoming).map(\.id)
        XCTAssertEqual(rows.suffix(3), ["month-2027-02-01", "b", "c"])
        XCTAssertEqual(drop(snapshot, upcoming, at: 0).item.startDate, today + 1)
        XCTAssertEqual(drop(snapshot, upcoming, at: 3).item.startDate, today + 2)
        XCTAssertEqual(drop(snapshot, upcoming, at: rows.count).item.startDate, today + 20)
        XCTAssertEqual(drop(snapshot, upcoming, at: rows.count).rows.suffix(3), ["b", "c", "new"])
        XCTAssertEqual(drop(snapshot, upcoming, at: rows.count - 1).rows.suffix(3), ["b", "new", "c"])
        XCTAssertEqual(drop(snapshot, upcoming, at: rows.count - 2).item.startDate, Day("2027-02-01"))
    }

    func testTagsReachThroughContainers() {
        let snapshot = Snapshot([
            make(.tag, "outer", 1), make(.tag, "inner", 2) { $0.parent = "outer" }, make(.area, "area", 1) { $0.tags = ["inner"] },
            make(.project, "p", 1) { $0.area = "area" }, make(.todo, "a", 1) { $0.project = "p" }, make(.todo, "b", 2),
        ], today: today)
        XCTAssertEqual(snapshot.rows(for: .list(.anytime), tag: "outer").compactMap(\.item?.id), ["a"])
        XCTAssertEqual(snapshot.trashing([snapshot["inner"]!]).filter { $0.kind == .area }.map(\.tags), [[]])
    }

    func testCompletedQueries() throws {
        let library = try temporaryLibrary()
        try library.save([
            make(.todo, "todo-aaaa", 1) { $0.project = "project-1"; $0.status = .completed; $0.title = "100% done" },
            make(.todo, "todo-bbbb", 1) { $0.project = "project-1"; $0.status = .completed; $0.title = "1000 done" },
        ])
        XCTAssertEqual(try library.completedCounts(), ["project-1": 2])
        XCTAssertEqual(try library.searchCompleted("DONE 100%").map(\.id), ["todo-aaaa"])
        XCTAssertEqual(try library.logged(in: "project-1").count, 2)
    }
}
