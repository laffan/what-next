import XCTest

/// Walks the main path through the app: add, plan, complete, organise.
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
    }

    private var field: XCUIElement { app.descendants(matching: .any)["todo-title"].firstMatch }

    private func addTodo(_ title: String) {
        app.buttons["New To-Do"].firstMatch.tap()
        nameTodo(title)
    }

    /// Fill in the to-do that has just opened, and close it.
    private func nameTodo(_ title: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The editor did not open")
        field.tap()
        field.typeText(title)
        app.buttons["done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), "\(title) is not listed")
    }

    /// Back to the main screen. On an iPad the sidebar is there already.
    private func showLists() {
        if UIDevice.current.userInterfaceIdiom == .phone { app.navigationBars.buttons.firstMatch.tap() }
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

        showLists()
        app.staticTexts["Today"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Buy oat milk"].waitForExistence(timeout: 5), "Not moved to Today")
        app.buttons["Complete Buy oat milk"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Buy oat milk"].waitForNonExistence(timeout: 5), "Still in Today after completing")

        showLists()
        app.staticTexts["Logbook"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Buy oat milk"].waitForExistence(timeout: 5), "Not in the Logbook")
    }

    /// Waits before it lets go. Without that, the drop can land before the list has made room there.
    private func drag(_ item: XCUIElement, to target: XCUIElement) {
        item.press(forDuration: 1.2, thenDragTo: target, withVelocity: .default, thenHoldForDuration: 1)
    }

    private func dragPlus(to target: XCUICoordinate) {
        app.buttons["New To-Do"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: target)
    }

    func testPlusDropsWhereItIsLetGo() {
        app.staticTexts["Inbox"].firstMatch.tap()
        addTodo("Third")
        addTodo("First")
        let (first, third) = (app.staticTexts["First"], app.staticTexts["Third"])
        XCTAssertLessThan(first.frame.midY, third.frame.midY, "A new to-do is not at the top")
        let gap = CGVector(dx: 0, dy: (third.frame.midY - first.frame.midY) / 2)
        dragPlus(to: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(gap))
        nameTodo("Second")
        let second = app.staticTexts["Second"]
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        XCTAssertLessThan(second.frame.midY, third.frame.midY)
    }

    func testPlusDropsOnAList() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "On an iPad the plus belongs to the list beside the sidebar")
        XCTAssertFalse(app.staticTexts["What Next"].exists, "The main screen has a title")
        dragPlus(to: app.staticTexts["Someday"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        nameTodo("Learn to sail")
        showLists()
        app.staticTexts["Someday"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Learn to sail"].waitForExistence(timeout: 5), "Not in Someday")
    }

    func testMoreMenuAndTapOutside() {
        app.staticTexts["Inbox"].firstMatch.tap()
        addTodo("Water plants")
        let row = app.staticTexts["Water plants"].firstMatch
        row.press(forDuration: 1.2)
        XCTAssertFalse(app.buttons["Duplicate"].exists, "A long press still opens the menu")

        row.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["More"].firstMatch.tap()
        let duplicate = app.buttons["Duplicate"].firstMatch
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), "The three dots do not open the menu")
        duplicate.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Not duplicated")
        XCTAssertTrue(field.exists, "Choosing from the menu closed the to-do")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Tapping empty space did not close the to-do")
        row.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        row.tap() // The duplicate, now the only one shown as a row
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Tapping another to-do did not close this one")
    }

    /// Swipes a row to the left, from the empty space beside its title.
    private func swipe(_ title: String) {
        let start = app.staticTexts[title].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 100, dy: 0))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -100, dy: 0)))
    }

    func testSwipeSelects() {
        app.staticTexts["Inbox"].firstMatch.tap()
        for title in ["Dates", "Cheese", "Bread", "Apples"] { addTodo(title) } // Each goes on top
        func row(_ title: String) -> XCUIElement { app.staticTexts[title].firstMatch }
        let tray = app.descendants(matching: .any)["selection-tray"].firstMatch
        XCTAssertFalse(tray.exists)

        swipe("Bread")
        XCTAssertTrue(tray.waitForExistence(timeout: 5), "A swipe did not select")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'")).firstMatch.exists, "There are handles")
        row("Apples").tap()
        XCTAssertFalse(field.exists, "A tap opened the to-do while selecting")
        keepScreenshot("selecting")

        // Dragging one of the two takes both
        drag(row("Apples"), to: row("Dates"))
        let moved = expectation(for: NSPredicate { _, _ in row("Cheese").frame.minY < min(row("Apples").frame.minY, row("Bread").frame.minY) }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed, "Not moved together")

        tray.buttons["Trash"].tap()
        XCTAssertTrue(row("Apples").waitForNonExistence(timeout: 5), "Not in the Trash")
        XCTAssertTrue(row("Bread").waitForNonExistence(timeout: 5), "Only one is in the Trash")
        XCTAssertTrue(tray.waitForNonExistence(timeout: 5), "The tray stayed with nothing chosen")

        swipe("Cheese")
        XCTAssertTrue(tray.waitForExistence(timeout: 5))
        swipe("Cheese")
        XCTAssertTrue(tray.waitForNonExistence(timeout: 5), "A second swipe did not take the choice back")
        row("Cheese").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "A tap no longer opens a to-do")
        app.buttons["done"].firstMatch.tap()

        showLists()
        app.staticTexts["Trash"].firstMatch.tap()
        swipe("Bread")
        tray.buttons["Put Back"].tap()
        XCTAssertTrue(row("Bread").waitForNonExistence(timeout: 5), "Not put back")
    }

    func testPostItFolds() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The system folds the sections of the iPad's sidebar")
        let header = app.buttons["post-it-section"].firstMatch, tile = app.buttons["post-it"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        header.tap()
        XCTAssertTrue(tile.waitForNonExistence(timeout: 5), "Not folded")
        header.tap() // It is remembered, also for the next test.
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "Not unfolded")
    }

    func testProject() {
        app.buttons["New List"].firstMatch.tap()
        app.buttons["New Project"].firstMatch.tap()
        let title = app.descendants(matching: .any)["place-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Paint kitchen\n")
        addTodo("Buy tape")
        showLists()
        XCTAssertTrue(app.buttons["post-it"].firstMatch.waitForExistence(timeout: 5))
        app.swipeUp() // Projects are below the post-it and the lists.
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
        XCTAssertTrue(paper.buttons["delete-item"].waitForExistence(timeout: 5), "Tapping a text did not select it")
        XCTAssertFalse(field.exists)
        paper.buttons["Call Sam"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Tapping a selected text did not edit it")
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

    /// Drags a handle of the selected item by a part of the paper's width.
    private func drag(_ handle: String, on paper: XCUIElement, dx: Double, dy: Double) {
        let from = paper.descendants(matching: .any)[handle].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let side = paper.frame.width
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: dx * side, dy: dy * side)))
    }

    func testPostItHandles() {
        let paper = openPostIt()
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45)).doubleTap()
        let field = app.descendants(matching: .any)["post-it-text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Call Sam")
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap()
        let text = paper.buttons["Call Sam"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.tap()
        XCTAssertTrue(paper.buttons["delete-item"].waitForExistence(timeout: 5), "No handles")
        let small = text.frame
        drag("resize", on: paper, dx: 0.12, dy: 0.05)
        let large = text.frame
        XCTAssertGreaterThan(large.width, small.width * 1.3, "Not resized")
        XCTAssertEqual(large.midX, small.midX, accuracy: 3, "Resizing moved it")
        keepScreenshot("post-it-resized")
        drag("rotate", on: paper, dx: -0.02, dy: 0.25)
        XCTAssertGreaterThan(text.frame.height, large.height * 1.5, "Not turned")
        keepScreenshot("post-it-turned")
        let before = text.frame
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: paper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
        XCTAssertGreaterThan(text.frame.midY, before.midY + 20, "Not moved")
        paper.buttons["delete-item"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "Not deleted")
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 5), "Deleting was not undone")
    }

    func testPostItPicture() {
        // Wider than high and larger than the paper
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 1000)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1000))
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 500, y: 200, width: 600, height: 600))
        }
        let paper = openPostIt()
        app.buttons["Paste"].firstMatch.tap()
        let picture = paper.buttons["Picture"]
        XCTAssertTrue(picture.waitForExistence(timeout: 15), "Nothing was pasted")
        XCTAssertEqual(picture.frame.width / picture.frame.height, 1.6, accuracy: 0.05, "Out of shape")
        XCTAssertLessThan(picture.frame.width, paper.frame.width * 0.6, "Not scaled down")
        XCTAssertTrue(paper.buttons["delete-item"].waitForExistence(timeout: 5), "A pasted picture is not selected")
        let width = picture.frame.width
        drag("resize", on: paper, dx: 0.1, dy: 0.06)
        XCTAssertGreaterThan(picture.frame.width, width * 1.2, "Not resized")
        keepScreenshot("post-it-picture")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["post-it"].firstMatch.waitForExistence(timeout: 5))
        keepScreenshot("post-it-picture-sidebar")
        _ = openPostIt()
        picture.tap()
        paper.buttons["delete-item"].tap()
        XCTAssertTrue(picture.waitForNonExistence(timeout: 5), "Not deleted")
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

    /// Clicking with ⌘ and ⇧ held, and dragging what that selects to a list in the sidebar.
    func testHeldKeysAndDraggingToTheSidebar() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Needs an iPad")
        app.staticTexts["Inbox"].firstMatch.tap()
        let titles = ["Apples", "Bread", "Cheese", "Dates", "Eggs"]
        for title in titles.reversed() { addTodo(title) } // Each goes on top
        func row(_ title: String) -> XCUIElement { app.staticTexts[title].firstMatch }
        let tray = app.descendants(matching: .any)["selection-tray"].firstMatch

        XCUIElement.perform(withKeyModifiers: .command) { row("Apples").tap() }
        XCTAssertTrue(tray.waitForExistence(timeout: 5), "A ⌘-click did not select")
        XCTAssertFalse(field.exists, "A ⌘-click opened the to-do")
        XCUIElement.perform(withKeyModifiers: .shift) { row("Dates").tap() }
        XCUIElement.perform(withKeyModifiers: .command) { row("Bread").tap() }
        keepScreenshot("held-keys")

        // Now Apples, Cheese and Dates
        drag(row("Cheese"), to: app.staticTexts["Today"].firstMatch)
        for title in ["Apples", "Cheese", "Dates"] { XCTAssertTrue(row(title).waitForNonExistence(timeout: 5), "\(title) is still in the Inbox") }
        for title in ["Bread", "Eggs"] { XCTAssertTrue(row(title).exists, "\(title) was not selected and is gone") }
        XCTAssertTrue(tray.waitForNonExistence(timeout: 5), "What has left the list is still selected")
        app.staticTexts["Today"].firstMatch.tap()
        for title in ["Apples", "Cheese", "Dates"] { XCTAssertTrue(row(title).waitForExistence(timeout: 5), "\(title) is not in Today") }
    }

    /// Between and beside its texts, a tap in an open to-do leaves it open.
    func testTapsInAnOpenTodo() {
        app.staticTexts["Inbox"].firstMatch.tap()
        addTodo("Trip")
        app.staticTexts["Trip"].firstMatch.tap()
        let checklist = app.buttons["Checklist"].firstMatch
        XCTAssertTrue(checklist.waitForExistence(timeout: 5), "The to-do did not open")
        checklist.tap()
        app.typeText("Passport\nTickets") // Few enough to stay above the keyboard
        let places = [
            ("above the title", field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -8))),
            ("beside the buttons", checklist.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -140, dy: 0))),
        ]
        for (place, point) in places {
            point.tap()
            XCTAssertFalse(field.waitForNonExistence(timeout: 1), "A tap \(place) closed the to-do")
        }
        keepScreenshot("open-todo")
    }

    /// In an open to-do, the keys for moving are for its checklist, undo is for everything, and notes know Markdown.
    func testKeysWhileWriting() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Needs an iPad")
        func line(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Checklist item' AND value == %@", text)).firstMatch
        }
        func expect(_ first: String, above second: String, _ message: String, line number: UInt = #line) {
            let done = expectation(for: NSPredicate { _, _ in
                line(first).exists && line(second).exists && line(first).frame.minY < line(second).frame.minY
            }, evaluatedWith: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 5), .completed, message, line: number)
        }
        app.staticTexts["Inbox"].firstMatch.tap()
        addTodo("Trip")
        app.staticTexts["Trip"].firstMatch.tap()
        app.buttons["Checklist"].firstMatch.tap()
        XCTAssertTrue(line("").waitForExistence(timeout: 5), "No checklist item was added")
        app.typeText("Passport\n")
        XCTAssertTrue(line("").waitForExistence(timeout: 5), "Return did not add the next one")
        app.typeText("Tickets")
        expect("Passport", above: "Tickets", "Not in the order they were written")
        app.typeKey(.upArrow, modifierFlags: .command)
        expect("Tickets", above: "Passport", "⌘↑ did not move the checklist item")
        app.typeKey("z", modifierFlags: .command)
        expect("Passport", above: "Tickets", "Moving was not undone")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(line("Tickets").waitForNonExistence(timeout: 5), "Typing was not undone")

        // Without ⌘ the arrows go from one to the other.
        app.typeText("Tickets")
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeText("!")
        XCTAssertTrue(line("Passport").waitForNonExistence(timeout: 5), "↑ did not go to the item above")
        XCTAssertTrue(line("Tickets").exists, "After ↑ the item below was still written in")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeText("!")
        XCTAssertTrue(line("Tickets").waitForNonExistence(timeout: 5), "↓ did not go to the item below")

        let notes = app.textViews["Notes"].firstMatch
        notes.tap()
        app.typeText("bring")
        app.typeKey("b", modifierFlags: .command)
        XCTAssertEqual(notes.value as? String, "**bring**", "⌘B did not format the word")
        keepScreenshot("notes-markdown")
    }

    /// The keys of Things, on an iPad with a keyboard.
    /// `.return`, `.escape` and a plain `.delete` would send nothing here, so this uses "\\n" and ⌘., and leaves deleting out.
    func testKeyboard() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Needs an iPad")
        app.staticTexts["Inbox"].firstMatch.tap()
        for title in ["Cheese", "Bread", "Apples"] { addTodo(title) } // Each goes on top
        func row(_ title: String) -> XCUIElement { app.staticTexts[title].firstMatch }
        func order() -> [String] { ["Apples", "Bread", "Cheese"].filter { row($0).exists }.sorted { row($0).frame.minY < row($1).frame.minY } }
        func expect(_ expected: [String], _ message: String, line: UInt = #line) {
            let done = expectation(for: NSPredicate { _, _ in order() == expected }, evaluatedWith: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 5), .completed, "\(message): \(order())", line: line)
        }
        let title = app.descendants(matching: .any)["todo-title"].firstMatch

        // Choose the first, then move it down
        app.typeKey(.downArrow, modifierFlags: [])
        keepScreenshot("keyboard-selected")
        app.typeKey(.downArrow, modifierFlags: .command)
        expect(["Bread", "Apples", "Cheese"], "⌘↓ did not move the chosen to-do")
        app.typeKey(.downArrow, modifierFlags: [.command, .option])
        expect(["Bread", "Cheese", "Apples"], "⌥⌘↓ did not move it to the end")
        app.typeKey(.upArrow, modifierFlags: [.command, .option])
        expect(["Apples", "Bread", "Cheese"], "⌥⌘↑ did not move it to the top")

        // Open the second and write: the same keys belong to the text now
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Return did not open the to-do")
        XCTAssertEqual(title.value as? String, "Bread")
        title.tap()
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText(" and x")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        app.typeText("butter")
        XCTAssertEqual(title.value as? String, "Bread and butter", "Space or delete did not reach the text")
        app.typeKey("\n", modifierFlags: .command)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "⌘Return did not close the to-do")

        // It stays chosen, so extending starts there
        app.typeKey(.upArrow, modifierFlags: .shift)
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(row("Bread and butter").waitForNonExistence(timeout: 5), "⌘T did not plan it")
        expect(["Cheese"], "⇧↑ did not extend the selection")
        app.typeKey("z", modifierFlags: .command)
        expect(["Apples", "Cheese"], "Not undone")

        // The system has these two for searching in a text
        app.typeKey("a", modifierFlags: .command)
        app.typeKey("e", modifierFlags: .command)
        expect([], "⌘E did not plan them for this evening")
        app.typeKey("z", modifierFlags: .command)
        expect(["Apples", "Cheese"], "Not undone")
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(app.textFields["Quick Find"].waitForExistence(timeout: 5), "⌘F did not open Quick Find")
        app.buttons["Cancel"].firstMatch.tap()

        // Going places
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(row("Apples").waitForNonExistence(timeout: 5))
        app.typeKey(.leftArrow, modifierFlags: .command)
        XCTAssertTrue(row("Apples").waitForExistence(timeout: 5), "⌘← did not go back")
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Space did not start a to-do")
        app.typeKey(".", modifierFlags: .command)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Escape did not close it")

        // A tap in the sidebar gives it the keyboard, but the arrows are for the list.
        // These keys do not go where those of a real keyboard go, which iPadOS sends to the row with the focus first.
        // So this can pass while a real keyboard fails. Try changes to `ListKeys` with one.
        app.staticTexts["Anytime"].firstMatch.tap()
        XCTAssertTrue(row("Apples").waitForNonExistence(timeout: 5))
        app.staticTexts["Inbox"].firstMatch.tap()
        XCTAssertTrue(row("Apples").waitForExistence(timeout: 5))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(title.waitForExistence(timeout: 5), "↓ after a tap in the sidebar did not select a to-do")
        XCTAssertEqual(title.value as? String, "Apples")
        app.typeKey("\n", modifierFlags: .command)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "⌘Return did not close the to-do")

        // With ⇧ the range grows and shrinks at the end that moves, also right after a tap in the sidebar
        app.staticTexts["Anytime"].firstMatch.tap()
        XCTAssertTrue(row("Apples").waitForNonExistence(timeout: 5))
        app.staticTexts["Inbox"].firstMatch.tap()
        XCTAssertTrue(row("Apples").waitForExistence(timeout: 5))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: .shift)
        app.typeKey(.downArrow, modifierFlags: .shift)
        app.typeKey(.upArrow, modifierFlags: .shift)
        app.typeKey("t", modifierFlags: .command)
        expect(["Cheese"], "⇧↓ did not select the two at the top")
    }
}
