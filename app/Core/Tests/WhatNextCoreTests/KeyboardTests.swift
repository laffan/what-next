import XCTest
@testable import WhatNextCore

final class KeyboardTests: XCTestCase {
    private let ids = ["a", "b", "c", "d"]

    func testArrows() {
        var cursor = ListCursor()
        XCTAssertEqual(cursor.step(1, extend: false, from: [], in: ids), ["a"], "Down starts at the top")
        XCTAssertEqual(cursor.step(-1, extend: false, from: [], in: ids), ["d"], "Up starts at the bottom")
        XCTAssertEqual(cursor.step(1, extend: false, from: ["b"], in: ids), ["c"])
        XCTAssertEqual(cursor.step(1, extend: false, from: ["d"], in: ids), ["d"], "Stops at the end")
        XCTAssertEqual(cursor.step(1, extend: false, from: ["gone"], in: ids), ["a"])
        XCTAssertEqual(cursor.step(1, extend: false, from: [], in: []), [])
    }

    func testExtending() {
        var cursor = ListCursor()
        var chosen = cursor.step(1, extend: false, from: ["a"], in: ids)
        chosen = cursor.step(1, extend: true, from: chosen, in: ids)
        XCTAssertEqual(chosen, ["b", "c"])
        chosen = cursor.step(-1, extend: true, from: chosen, in: ids)
        XCTAssertEqual(chosen, ["b"], "Going back shrinks it")
        chosen = cursor.step(-1, extend: true, from: chosen, in: ids)
        XCTAssertEqual(chosen, ["a", "b"], "And then grows the other way")
        XCTAssertEqual(cursor.lead, "a")
        XCTAssertEqual(cursor.step(1, extend: false, from: ["b", "c"], in: ids), ["d"], "Moves on from the edge of a selection made by touch")
    }

    func testJumping() {
        var cursor = ListCursor()
        XCTAssertEqual(cursor.jump(toEnd: true, extend: false, from: ["b"], in: ids), ["d"])
        XCTAssertEqual(cursor.jump(toEnd: false, extend: false, from: ["b"], in: ids), ["a"])
        XCTAssertEqual(cursor.jump(toEnd: true, extend: true, from: ["b"], in: ids), ["b", "c", "d"])
        XCTAssertEqual(cursor.jump(toEnd: false, extend: true, from: ["b", "c"], in: ids), ["a", "b", "c"])
    }

    /// a, b, then a heading with c and d
    private func project() -> Snapshot {
        var heading = Item(.heading, id: "h", title: "Later")
        heading.project = "p"
        let todos = ids.enumerated().map { index, id in
            var todo = Item(.todo, id: id, title: id)
            todo.move(project: "p", heading: index < 2 ? nil : "h")
            todo.position = Double(index)
            return todo
        }
        return Snapshot([Item(.project, id: "p", title: "Project"), heading] + todos)
    }

    private func order(_ snapshot: Snapshot, _ destination: Destination) -> [String] { snapshot.rows(for: destination).map(\.id) }

    func testMovingInAProject() {
        func after(_ ids: Set<String>, _ step: MoveStep) -> [String] {
            var snapshot = project()
            snapshot.apply(snapshot.move(snapshot.rows(for: .project("p")), ids: ids, step, in: .project("p")))
            return order(snapshot, .project("p"))
        }
        XCTAssertEqual(order(project(), .project("p")), ["a", "b", "h", "c", "d"])
        XCTAssertEqual(after(["b"], .up), ["b", "a", "h", "c", "d"])
        XCTAssertEqual(after(["a"], .up), ["a", "b", "h", "c", "d"], "Already first")
        XCTAssertEqual(after(["a"], .down), ["b", "a", "h", "c", "d"])
        XCTAssertEqual(after(["b"], .down), ["a", "h", "b", "c", "d"], "Below the heading")
        XCTAssertEqual(after(["c"], .up), ["a", "b", "c", "h", "d"], "Above the heading")
        XCTAssertEqual(after(["d"], .top), ["a", "b", "h", "d", "c"], "First under its heading")
        XCTAssertEqual(after(["a"], .bottom), ["b", "a", "h", "c", "d"])
        XCTAssertEqual(after(["c", "d"], .up), ["a", "b", "c", "d", "h"])
    }

    func testMovingInAnytimeKeepsTheProject() {
        let snapshot = project()
        let rows = snapshot.rows(for: .list(.anytime))
        let first = rows.compactMap(\.item).first!.id
        XCTAssertNil(rows[0].item, "The project's name is above it")
        XCTAssertEqual(snapshot.move(rows, ids: [first], .up, in: .list(.anytime)), [])
    }
}
