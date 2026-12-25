import XCTest
@testable import WhatNextCore

final class PostItTests: XCTestCase {
    private let stroke = PostItMark(.ink([.init(x: 100, y: 100, width: 10), .init(x: 300, y: 100, width: 14)]), position: 1)
    private let text = PostItMark(.text("Milk 🥛", room: 900, .init(x: 40, y: 500, size: 120, angle: -15)), position: 2)
    private let picture = PostItMark(.picture("aGVsbG8=", ratio: 0.75, .init(x: 200, y: 200, size: 500, angle: 90)), position: 3)

    func testMarksSurviveTheLibrary() throws {
        let library = try temporaryLibrary()
        try library.save([picture.item, text.item, stroke.item])
        XCTAssertEqual(Snapshot(try library.live()).postIt, [stroke, text, picture])
        // Saving the same marks again changes nothing, so nothing more is sent.
        let sent = try library.pendingChanges()
        try library.merge(sent: sent, incoming: [], position: .init(epoch: "e", cursor: 1))
        try library.save([picture.item, text.item, stroke.item])
        XCTAssertEqual(try library.pendingChanges(), [])
        // Moving a picture does not send the picture again.
        var moved = picture
        moved.placement?.x = 10
        try library.save([moved.item])
        XCTAssertEqual(try library.pendingChanges().map { Set($0.fields.keys) }, [["x"]])
    }

    /// The server checks the fields it knows for a checklist line and passes on the others.
    func testMarksAreValidForTheServer() throws {
        let valid = "^[A-Za-z0-9-]{8,64}$"
        XCTAssertNotNil(PostIt.id.range(of: valid, options: .regularExpression))
        for item in [stroke.item, text.item, picture.item] {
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
        let moved = PostItMark(.text("Milk 🥛", room: 900, .init(x: 600, y: 20, size: 200, angle: 40)), id: text.id, position: 2)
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

    /// Texts written before they could be resized have only a corner.
    func testEarlierTexts() {
        var item = Item(.checklist, title: "Eggs")
        item.todo = PostIt.id
        item.extra = ["x": .int(100), "y": .int(50)]
        XCTAssertEqual(PostItMark(item)?.content, .text("Eggs", room: 860, .init(x: 100, y: 50, size: 80, angle: 0)))
    }

    func testAdjusting() {
        let place = Placement(x: 100, y: 100, size: 100)
        func adjust(_ scale: Double, _ turn: Double) -> Placement { place.adjusted(scale: scale, turn: turn, width: 200, height: 100, sizes: 50...150) }
        XCTAssertEqual(adjust(1.5, 0), .init(x: 50, y: 75, size: 150), "The middle stays where it is")
        XCTAssertEqual(adjust(9, 0), adjust(1.5, 0), "No larger than allowed")
        XCTAssertEqual(adjust(0.1, 0), .init(x: 150, y: 125, size: 50))
        XCTAssertEqual(adjust(1, 30).angle, 30)
        XCTAssertEqual(adjust(1, 87).angle, 90, "Snaps upright")
        XCTAssertEqual(adjust(1, -2).angle, 0, "Snaps level")
        XCTAssertEqual(adjust(1, 270).angle, -90)
    }

    func testPicturesAreSentInBatches() throws {
        let library = try temporaryLibrary()
        let big = String(repeating: "A", count: 400_000)
        try library.save((0..<7).map { PostItMark(.picture(big, ratio: 1, .init(x: 0, y: 0, size: 100)), position: Double($0)).item })
        var rounds: [Int] = []
        while case let sent = try library.pendingChanges(), !sent.isEmpty {
            rounds.append(sent.count)
            try library.merge(sent: sent, incoming: [], position: .init(epoch: "e", cursor: 1))
        }
        XCTAssertEqual(rounds, [3, 3, 1])
        try library.save([PostItMark(.picture(String(repeating: "A", count: 3_000_000), ratio: 1, .init(x: 0, y: 0, size: 100)), position: 9).item])
        XCTAssertEqual(try library.pendingChanges().count, 1, "A large one still goes")
    }

    func testDamagedInkIsSkipped() {
        var item = stroke.item
        item.extra["ink"] = .string("1,2 x,y,z 10,20,5 nan,1,1")
        XCTAssertEqual(PostItMark(item)?.content, .ink([.init(x: 10, y: 20, width: 5)]))
        item.extra["ink"] = .string("")
        XCTAssertNil(PostItMark(item))
    }
}
