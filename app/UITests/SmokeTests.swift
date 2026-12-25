import XCTest

/// Walks the main path through the app: add, plan, complete, organise.
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
    }

    private func addTodo(_ title: String) {
        app.buttons["New To-Do"].firstMatch.tap()
        let field = app.descendants(matching: .any)["todo-title"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The editor did not open")
        field.tap()
        field.typeText(title)
        app.buttons["done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), "\(title) is not listed")
    }

    func testAddPlanAndComplete() {
        app.staticTexts["Inbox"].firstMatch.tap()
        addTodo("Buy oat milk")
        addTodo("Call Bob")

        app.staticTexts["Buy oat milk"].tap()
        app.buttons["When"].firstMatch.tap()
        let today = app.descendants(matching: .any)["when-Today"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        today.tap()
        app.buttons["done"].firstMatch.tap()

        app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["Today"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Buy oat milk"].waitForExistence(timeout: 5), "Not moved to Today")
        app.buttons["Complete Buy oat milk"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Buy oat milk"].waitForNonExistence(timeout: 5), "Still in Today after completing")

        app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["Logbook"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Buy oat milk"].waitForExistence(timeout: 5), "Not in the Logbook")
    }

    func testProject() {
        app.buttons["New List"].firstMatch.tap()
        app.buttons["New Project"].firstMatch.tap()
        let title = app.descendants(matching: .any)["place-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Paint kitchen\n")
        addTodo("Buy tape")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Paint kitchen"].waitForExistence(timeout: 5), "Project is not in the sidebar")
    }

    private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openPostIt() -> XCUIElement {
        let tile = app.buttons["post-it"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "No post-it in the sidebar")
        tile.tap()
        let paper = app.descendants(matching: .any)["post-it-paper"].firstMatch
        XCTAssertTrue(paper.waitForExistence(timeout: 5), "The post-it did not open")
        return paper
    }

    func testPostItText() {
        let paper = openPostIt()
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.2)).doubleTap()
        let field = app.descendants(matching: .any)["post-it-text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Double-tapping did not start a text")
        field.typeText("Call Sam")
        // Leaving one text for another
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).doubleTap()
        XCTAssertTrue(paper.buttons["Call Sam"].waitForExistence(timeout: 5))
        field.typeText("🍋")
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.85)).tap()
        keepScreenshot("post-it-text")

        paper.buttons["Call Sam"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Tapping a text did not edit it")
        field.typeText(" today")
        app.buttons["Done"].firstMatch.tap()
        let tile = app.buttons["post-it"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        XCTAssertTrue((tile.value as? String ?? "").contains("today"), "The sidebar shows \(tile.value ?? "nothing")")
        keepScreenshot("post-it-sidebar")

        _ = openPostIt()
        app.buttons["Clear Post-it"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label == 'Clear Post-it'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.descendants(matching: .any)["post-it-paper"].buttons["🍋"].waitForNonExistence(timeout: 5), "Not cleared")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["post-it-paper"].buttons["🍋"].waitForExistence(timeout: 5), "Clearing was not undone")
    }

    func testPostItDrawing() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Only the iPad has a pencil")
        app.terminate()
        app.launchArguments.append("-uitest-finger-draws")
        app.launch()
        let paper = openPostIt()
        func drag(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
            paper.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1))
                .press(forDuration: 0, thenDragTo: paper.coordinate(withNormalizedOffset: CGVector(dx: x2, dy: y2)))
        }
        let hint = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Draw with Apple Pencil'")).firstMatch
        XCTAssertTrue(hint.exists)
        drag(0.2, 0.2, 0.8, 0.3)
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5), "Nothing was drawn")
        drag(0.2, 0.7, 0.8, 0.6)
        keepScreenshot("post-it-drawn")
        app.buttons["Eraser"].firstMatch.tap()
        drag(0.5, 0.1, 0.5, 0.45)
        keepScreenshot("post-it-one-erased")
        XCTAssertFalse(hint.exists, "Both strokes are gone")
        drag(0.5, 0.45, 0.5, 0.9)
        XCTAssertTrue(hint.waitForExistence(timeout: 5), "The second stroke is still there")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5), "Erasing was not undone")
    }

    func testPostItLink() {
        app.open(URL(string: "whatnext://post-it")!)
        XCTAssertTrue(app.descendants(matching: .any)["post-it-paper"].firstMatch.waitForExistence(timeout: 10), "The widget's link did not open the post-it")
    }

    func testSettingsOffersImport() {
        app.buttons["Settings"].firstMatch.tap()
        let button = app.buttons["Import from Things…"].firstMatch
        for _ in 0..<4 where !(button.exists && button.isHittable) { app.swipeUp() }
        XCTAssertTrue(button.exists, "Settings has no import")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "settings-import"
        shot.lifetime = .keepAlways
        add(shot)
        button.tap()
        XCTAssertTrue(app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].waitForExistence(timeout: 10)
            || app.buttons["Cancel"].waitForExistence(timeout: 5), "The file browser did not open")
    }
}
