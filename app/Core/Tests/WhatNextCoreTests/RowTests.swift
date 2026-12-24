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
