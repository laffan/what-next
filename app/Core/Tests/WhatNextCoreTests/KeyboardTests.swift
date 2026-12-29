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

    func testJumpingKeepsWhatWasExtended() {
        var cursor = ListCursor()
        let chosen = cursor.step(1, extend: true, from: ["b"], in: ids)
        XCTAssertEqual(chosen, ["b", "c"])
        XCTAssertEqual(cursor.jump(toEnd: true, extend: true, from: chosen, in: ids), ["b", "c", "d"])
        XCTAssertEqual(cursor.jump(toEnd: false, extend: true, from: ["b", "c", "d"], in: ids), ["a", "b"], "Turns around where it started")
    }

    func testClicksWithKeys() {
        let ids = ["a", "b", "c", "d", "e", "f"]
        var cursor = ListCursor()
        XCTAssertEqual(cursor.extend(to: "c", from: [], in: ids), ["c"], "Nothing to extend from")
        var chosen = cursor.extend(to: "e", from: ["c"], in: ids)
        XCTAssertEqual(chosen, ["c", "d", "e"])
        chosen = cursor.extend(to: "a", from: chosen, in: ids)
        XCTAssertEqual(chosen, ["a", "b", "c"], "Turns around where it started")
        chosen = cursor.toggle("e", in: chosen)
        XCTAssertEqual(chosen, ["a", "b", "c", "e"])
        chosen = cursor.step(1, extend: true, from: chosen, in: ids)
        XCTAssertEqual(chosen, ["a", "b", "c", "e", "f"], "Goes on from the ⌘-click and leaves the others")
        chosen = cursor.toggle("b", in: chosen)
        XCTAssertEqual(chosen, ["a", "c", "e", "f"])
        XCTAssertEqual(cursor.step(1, extend: false, from: chosen, in: ids), ["f"])
        XCTAssertEqual(cursor.extend(to: "gone", from: ["a"], in: ids), ["a"])
        XCTAssertEqual(cursor.extend(to: "a", from: ["c", "d"], in: ids), ["a", "b", "c", "d"], "A selection made by other means")
    }

    func testAllThenShrinking() {
        var cursor = ListCursor()
        let chosen = cursor.all(ids)
        XCTAssertEqual(chosen, ["a", "b", "c", "d"])
        XCTAssertEqual(cursor.step(-1, extend: true, from: chosen, in: ids), ["a", "b", "c"])
        XCTAssertEqual(cursor.all([]), [])
    }

    /// The Mac's list handles clicks itself. The arrow keys have to go on from them.
    func testFollowingClicks() {
        let ids = ["a", "b", "c", "d", "e", "f"]
        func after(_ clicks: [Set<String>]) -> ListCursor {
            var cursor = ListCursor()
            for (old, new) in zip([[]] + clicks, clicks) { cursor.follow(new, from: old, in: ids) }
            return cursor
        }
        func ends(_ clicks: Set<String>...) -> [String?] { let cursor = after(clicks); return [cursor.anchor, cursor.lead] }
        XCTAssertEqual(ends(["b"]), ["b", "b"])
        XCTAssertEqual(ends(["b"], ["b", "c", "d"]), ["b", "d"], "⇧-click below")
        XCTAssertEqual(ends(["d"], ["b", "c", "d"]), ["d", "b"], "⇧-click above")
        XCTAssertEqual(ends(["b"], ["b", "c", "d"], ["b", "c"]), ["b", "c"], "⇧-click that shrinks")
        XCTAssertEqual(ends(["d"], ["b", "c", "d"], ["d", "e"]), ["d", "e"], "⇧-click on the other side")
        XCTAssertEqual(ends(["b"], ["b", "d"]), ["d", "d"], "⌘-click")
        XCTAssertEqual(ends(["b"], ["b", "d"], ["b"]), ["b", "b"], "⌘-click that takes it back")
        XCTAssertEqual(ends(["b"], []), [nil, nil])
        var cursor = after([["b"], ["b", "c", "d"]])
        XCTAssertEqual(cursor.step(-1, extend: true, from: ["b", "c", "d"], in: ids), ["b", "c"])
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

    func testMovingAChecklistItem() {
        var todo = Item(.todo), other = Item(.todo)
        todo.title = "Trip"
        other.title = "Other"
        let lines = ["a", "b", "c"].enumerated().map { offset, title in
            var line = Item(.checklist, title: title)
            line.todo = todo.id
            line.position = Double(offset)
            return line
        }
        var stranger = Item(.checklist, title: "x")
        stranger.todo = other.id
        var snapshot = Snapshot([todo, other, stranger] + lines)
        func order() -> [String] { snapshot.checklist(of: todo.id).map(\.title) }

        snapshot.apply(snapshot.moveLine(lines[0].id, .down))
        XCTAssertEqual(order(), ["b", "a", "c"])
        snapshot.apply(snapshot.moveLine(lines[0].id, .bottom))
        XCTAssertEqual(order(), ["b", "c", "a"])
        XCTAssertEqual(snapshot.moveLine(lines[0].id, .down), [], "Already last")
        XCTAssertEqual(snapshot.moveLine(lines[0].id, .bottom), [])
        snapshot.apply(snapshot.moveLine(lines[0].id, .up))
        XCTAssertEqual(order(), ["b", "a", "c"])
        snapshot.apply(snapshot.moveLine(lines[2].id, .top))
        XCTAssertEqual(order(), ["c", "b", "a"])
        XCTAssertEqual(snapshot.moveLine(lines[2].id, .up), [], "Already first")
        XCTAssertEqual(snapshot.moveLine("gone", .up), [])
        XCTAssertEqual(snapshot.moveLine(todo.id, .up), [], "Not a checklist item")
    }

    func testReturnInAFieldThatWraps() {
        func check(_ new: String, _ old: String, _ text: String, _ isReturn: Bool, line: UInt = #line) {
            let result = OneLine(new, was: old)
            XCTAssertEqual(result.text, text, line: line)
            XCTAssertEqual(result.isReturn, isReturn, line: line)
        }
        check("Milk\n", "Milk", "Milk", true)
        check("Mi\nlk", "Milk", "Milk", true)
        check("\n", "", "", true)
        check("Milk\n", "Mil", "Milk", true)
        check("Milk \n", "Milk ", "Milk", true)
        check("Oat milk\nBread", "Oat ", "Oat milk Bread", false)
        check("a\r\n\r\nb", "", "a b", false)
        check("Milk", "Mil", "Milk", false)
    }
}
