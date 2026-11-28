import XCTest

/// Run with a reachable local SWAP API and TEST_RUNNER_SWAP_TEST_SERVER_URL set.
@MainActor
final class MarketplaceFlowTests: XCTestCase {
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
