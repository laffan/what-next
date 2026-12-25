import XCTest
@testable import WhatNextCore

final class PostItTests: XCTestCase {
    private let stroke = PostItMark(.ink([.init(x: 100, y: 100, width: 10), .init(x: 300, y: 100, width: 14)]), position: 1)
    private let text = PostItMark(.text(x: 40, y: 500, "Milk 🥛"), position: 2)

    func testMarksSurviveTheLibrary() throws {
        let library = try temporaryLibrary()
        try library.save([text.item, stroke.item])
        XCTAssertEqual(Snapshot(try library.live()).postIt, [stroke, text])
        // Saving the same marks again changes nothing, so nothing more is sent.
        let sent = try library.pendingChanges()
        try library.merge(sent: sent, incoming: [], position: .init(epoch: "e", cursor: 1))
        try library.save([text.item, stroke.item])
        XCTAssertEqual(try library.pendingChanges(), [])
    }

    /// The server checks the fields it knows for a checklist line and passes on the others.
    func testMarksAreValidForTheServer() throws {
        let valid = "^[A-Za-z0-9-]{8,64}$"
        XCTAssertNotNil(PostIt.id.range(of: valid, options: .regularExpression))
        for item in [stroke.item, text.item] {
            XCTAssertEqual(item.kind, .checklist)
            XCTAssertNotNil(item.id.range(of: valid, options: .regularExpression))
            XCTAssertTrue(Set(item.fields.keys).isSuperset(of: ["title", "done", "todo", "position", "deleted"]))
        }
    }

    func testMarksFromTwoDevicesMerge() throws {
        let (pad, phone) = (try temporaryLibrary(), try temporaryLibrary())
        try pad.save([stroke.item])
        try phone.save([text.item])
        try phone.merge(sent: [], incoming: pad.pendingChanges(), position: .init(epoch: "e", cursor: 1))
        XCTAssertEqual(Snapshot(try phone.live()).postIt, [stroke, text])
    }

    func testEraseAndUndo() throws {
        let library = try temporaryLibrary()
        try library.save([stroke.item, text.item])
        var gone = stroke.item
        gone.deleted = true
        let before = try library.save([gone])
        XCTAssertEqual(Snapshot(try library.live()).postIt, [text])
        _ = try library.undo(before: before, after: [gone])
        XCTAssertEqual(Snapshot(try library.live()).postIt, [stroke, text])
    }

    func testMovingTextCanBeUndone() throws {
        let library = try temporaryLibrary()
        try library.save([text.item])
        let moved = PostItMark(.text(x: 600, y: 20, "Milk 🥛"), id: text.id, position: 2)
        let before = try library.save([moved.item])
        XCTAssertEqual(Snapshot(try library.live()).postIt, [moved])
        _ = try library.undo(before: before, after: [moved.item])
        XCTAssertEqual(Snapshot(try library.live()).postIt, [text])
    }

    func testEraserReach() {
        XCTAssertTrue(stroke.isInk(within: 20, ofX: 200, y: 110), "Between two points")
        XCTAssertTrue(stroke.isInk(within: 20, ofX: 85, y: 100), "Just past the end")
        XCTAssertFalse(stroke.isInk(within: 20, ofX: 200, y: 140))
        XCTAssertFalse(text.isInk(within: 500, ofX: 40, y: 500))
        XCTAssertTrue(PostItMark(.ink([.init(x: 5, y: 5, width: 10)]), position: 1).isInk(within: 5, ofX: 8, y: 5), "A dot")
    }

    func testMarksStayOutOfListsAndSearch() throws {
        let snapshot = Snapshot([stroke.item, text.item])
        XCTAssertTrue(ListKind.allCases.allSatisfy { snapshot.list($0).isEmpty })
        XCTAssertEqual(snapshot.search("milk"), [])
    }

    func testDamagedInkIsSkipped() {
        var item = stroke.item
        item.extra["ink"] = .string("1,2 x,y,z 10,20,5 nan,1,1")
        XCTAssertEqual(PostItMark(item)?.content, .ink([.init(x: 10, y: 20, width: 5)]))
        item.extra["ink"] = .string("")
        XCTAssertNil(PostItMark(item))
    }
}
