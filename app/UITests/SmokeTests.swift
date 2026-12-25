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
