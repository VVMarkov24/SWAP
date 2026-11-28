import XCTest

/// Run with a reachable local SWAP API and TEST_RUNNER_SWAP_TEST_SERVER_URL set.
@MainActor
final class MarketplaceFlowTests: XCTestCase {
    func testWantsSuggestionsRequireSaving() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["SWAP_TEST_SERVER_URL"],
              let target = environment["SWAP_TEST_WANTS_TITLE"] else {
            throw XCTSkip("Requires a local marketplace with a published headphones listing from another trader.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-swapServerURL", server, "-swapExperience", "marketplace"]
        app.launch()

        let name = app.textFields["marketplace-name"]
        if name.waitForExistence(timeout: 5) {
            name.tap()
            name.typeText("Wants QA")
            app.buttons["Join marketplace"].tap()
        }

        let myItem = app.tabBars.buttons["My item"]
        XCTAssertTrue(myItem.waitForExistence(timeout: 20), app.debugDescription)
        myItem.tap()
        app.buttons["Offer an item"].tap()
        let title = app.textFields["market-item-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let offer = "Wants QA offer " + UUID().uuidString.prefix(6)
        title.tap()
        title.typeText(String(offer))
        let saveDraft = app.buttons["Save draft"]
        for _ in 0..<6 where !saveDraft.isHittable { app.swipeUp() }
        saveDraft.tap()
        XCTAssertTrue(app.staticTexts[String(offer)].waitForExistence(timeout: 15))

        let wants = app.tabBars.buttons["Wants"]
        let savedPick = app.buttons["Change ranking for " + target]
        func suggestAndPick() {
            XCTAssertTrue(wants.waitForExistence(timeout: 20))
            wants.tap()
            let request = app.descendants(matching: .any).matching(identifier: "market-wants-request").firstMatch
            XCTAssertTrue(request.waitForExistence(timeout: 10))
            request.tap()
            request.typeText("headphones")
            app.buttons["Suggest items"].tap()
            let add = app.buttons["Add " + target + " to picks"]
            XCTAssertTrue(add.waitForExistence(timeout: 20), app.debugDescription)
            for _ in 0..<3 where !add.isHittable { app.swipeUp() }
            XCTAssertFalse(savedPick.exists)
            add.tap()
            XCTAssertTrue(savedPick.waitForExistence(timeout: 10))
        }

        suggestAndPick()
        app.terminate()
        app.launch()
        XCTAssertTrue(wants.waitForExistence(timeout: 20))
        wants.tap()
        XCTAssertTrue(app.staticTexts["Nothing picked yet"].waitForExistence(timeout: 10))
        XCTAssertFalse(savedPick.exists)

        suggestAndPick()
        let saveWants = app.buttons["Save wants"]
        for _ in 0..<3 where !saveWants.isHittable { app.swipeUp() }
        saveWants.tap()
        XCTAssertTrue(saveWants.waitForNonExistence(timeout: 15), app.debugDescription)

        app.terminate()
        app.launch()
        XCTAssertTrue(wants.waitForExistence(timeout: 20))
        wants.tap()
        XCTAssertTrue(savedPick.waitForExistence(timeout: 10), app.debugDescription)
    }

    func testConnectAndSaveServerDraft() throws {
        guard let server = ProcessInfo.processInfo.environment["SWAP_TEST_SERVER_URL"] else {
            throw XCTSkip("Set SWAP_TEST_SERVER_URL to a local marketplace API.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-swapServerURL", server, "-swapExperience", "marketplace"]
        app.launch()

        let name = app.textFields["marketplace-name"]
        if name.waitForExistence(timeout: 5) {
            name.tap()
            name.typeText("Demo Trader")
            app.buttons["Join marketplace"].tap()
        }

        let myItem = app.tabBars.buttons["My item"]
        XCTAssertTrue(myItem.waitForExistence(timeout: 20), app.debugDescription)
        myItem.tap()
        app.buttons["Offer an item"].tap()
        let title = app.textFields["market-item-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        let itemName = "QA desk lamp " + UUID().uuidString.prefix(6)
        title.tap()
        title.typeText(String(itemName))

        let save = app.buttons["Save draft"]
        for _ in 0..<6 where !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.isHittable, app.debugDescription)
        save.tap()
        XCTAssertTrue(app.staticTexts[String(itemName)].waitForExistence(timeout: 15), app.debugDescription)

        app.terminate()
        app.launch()
        XCTAssertTrue(myItem.waitForExistence(timeout: 20), app.debugDescription)
        myItem.tap()
        XCTAssertTrue(app.staticTexts[String(itemName)].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testAcceptPreparedLoopAndSetMeetup() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["SWAP_TEST_SERVER_URL"], environment["SWAP_TEST_PREPARED_LOOP"] == "1" else {
            throw XCTSkip("Requires a saved marketplace session with a pending offer all peers accepted.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-swapServerURL", server, "-swapExperience", "marketplace"]
        app.launch()
        let accept = app.buttons["Accept swap"]
        XCTAssertTrue(accept.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<3 where !accept.isHittable { app.swipeUp() }
        XCTAssertTrue(accept.isHittable, app.debugDescription)
        accept.tap()

        let handover = app.buttons["Open handover"]
        XCTAssertTrue(handover.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<3 where !handover.isHittable { app.swipeUp() }
        handover.tap()
        let place = app.textFields["Meeting place"]
        XCTAssertTrue(place.waitForExistence(timeout: 15), app.debugDescription)
        place.tap()
        place.typeText("Lazur station")
        let save = app.buttons["Save handover"]
        for _ in 0..<3 where !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.isHittable, app.debugDescription)
        save.tap()
        XCTAssertTrue(app.staticTexts["Meetup details"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Lazur station"].exists)
        XCTAssertTrue(app.staticTexts["Share with Yoana"].exists)
    }
}
