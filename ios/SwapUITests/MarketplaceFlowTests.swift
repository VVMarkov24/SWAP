import XCTest
import Foundation

/// Run with a reachable local SWAP API and TEST_RUNNER_SWAP_TEST_SERVER_URL set.
@MainActor
final class MarketplaceFlowTests: XCTestCase {
    private var displayArguments: [String] {
        let environment = ProcessInfo.processInfo.environment
        var arguments: [String] = []
        if let appearance = environment["SWAP_TEST_APPEARANCE"] { arguments += ["-AppleInterfaceStyle", appearance] }
        if let size = environment["SWAP_TEST_CONTENT_SIZE"] { arguments += ["-UIPreferredContentSizeCategoryName", size] }
        return arguments
    }

    func testSearchReportAndMysteryRequireAnExplicitPick() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["TEST_RUNNER_SWAP_TEST_SERVER_URL"] ?? environment["SWAP_TEST_SERVER_URL"] else {
            throw XCTSkip("Requires Nina's loopback marketplace fixture server.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let displayName = "Demo Trader"
        app.launchArguments = ["-swapServerURL", server, "-swapExperience", "marketplace"] + displayArguments
        app.launch()

        let name = app.textFields["marketplace-name"]
        if name.waitForExistence(timeout: 5) {
            name.tap()
            name.typeText(displayName)
            app.buttons["Join marketplace"].tap()
        }

        let wants = app.tabBars.buttons["Wants"]
        XCTAssertTrue(wants.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.tabBars.buttons["Discover"].exists)
        wants.tap()
        XCTAssertFalse(app.staticTexts["QA Headphones"].exists)

        // Browse a real published fixture before this trader has an offer.
        let request = app.textFields["market-wants-request"]
        XCTAssertTrue(request.waitForExistence(timeout: 10), app.debugDescription)
        if app.buttons["Clear search"].exists { app.buttons["Clear search"].tap() }
        request.tap()
        request.typeText("headphones")
        XCTAssertEqual(request.value as? String, "headphones", app.debugDescription)
        let suggest = app.buttons["Suggest items"]
        for _ in 0..<3 where !suggest.isHittable { app.swipeUp() }
        suggest.tap()
        let headphonesRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "QA Headphones")).firstMatch
        XCTAssertTrue(headphonesRow.waitForExistence(timeout: 20), app.debugDescription)
        headphonesRow.tap()
        XCTAssertTrue(app.staticTexts["Estimated 80–120 EUR"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Report estimate"].tap()
        let reason = app.textFields["estimate-report-reason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 10), app.debugDescription)
        reason.tap()
        reason.typeText("The estimate does not match comparable recent listings.")
        let send = app.buttons["Send report"]
        for _ in 0..<3 where !send.isHittable { app.swipeUp() }
        send.tap()
        XCTAssertTrue(app.staticTexts["Report sent"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["Done"].tap()
        app.buttons["Close"].tap()

        // Picks save to the account before this trader has an item.
        let addBeforeListing = app.buttons["Add QA Headphones to picks"]
        for _ in 0..<3 where !addBeforeListing.isHittable { app.swipeUp() }
        XCTAssertTrue(addBeforeListing.waitForExistence(timeout: 10), app.debugDescription)
        addBeforeListing.tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["Save wants"].exists)

        // The fixture server creates a published EUR 80–120 offer for this joined trader.
        var offerURL = URL(string: server)!
        offerURL.append(path: "qa/offer")
        var offerRequest = URLRequest(url: offerURL)
        offerRequest.httpMethod = "POST"
        offerRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        offerRequest.httpBody = try JSONSerialization.data(withJSONObject: ["displayName": displayName])
        let (offerData, offerResponse) = try await URLSession.shared.data(for: offerRequest)
        XCTAssertEqual((offerResponse as? HTTPURLResponse)?.statusCode, 200, String(decoding: offerData, as: UTF8.self))

        app.terminate()
        app.launch()
        XCTAssertTrue(wants.waitForExistence(timeout: 20), app.debugDescription)
        wants.tap()
        XCTAssertTrue(app.buttons["Change ranking for QA Headphones"].waitForExistence(timeout: 15), app.debugDescription)

        let reveal = app.buttons["Reveal a mystery item"]
        for _ in 0..<3 where !reveal.isHittable { app.swipeUp() }
        XCTAssertTrue(reveal.waitForExistence(timeout: 10), app.debugDescription)
        reveal.tap()
        XCTAssertTrue(app.staticTexts["QA Mystery Camera"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["QA Mystery Camera"].exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["Estimated 90–110 EUR"].exists, app.debugDescription)
        let addMystery = app.buttons["Add to picks"]
        XCTAssertTrue(addMystery.exists, app.debugDescription)
        XCTAssertFalse(app.buttons["In your picks"].exists)
        addMystery.tap()
        XCTAssertTrue(app.buttons["In your picks"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["Change ranking for QA Mystery Camera"].waitForExistence(timeout: 15), app.debugDescription)
        attachScreen(app, name: "Wants automatically saved")
    }

    func testWantsPicksSaveBeforeListingAndSurviveRelaunch() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["TEST_RUNNER_SWAP_TEST_PRELISTING_SERVER_URL"] ?? environment["SWAP_TEST_PRELISTING_SERVER_URL"] else {
            throw XCTSkip("Requires a dedicated fresh marketplace fixture for this pre-listing account.")
        }
        let target = environment["SWAP_TEST_WANTS_TITLE"] ?? "QA Headphones"
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-swapServerURL", server, "-swapExperience", "marketplace"] + displayArguments
        app.launch()
        let name = app.textFields["marketplace-name"]
        if name.waitForExistence(timeout: 5) {
            name.tap()
            name.typeText("Wants QA")
            app.buttons["Join marketplace"].tap()
        }
        let myItem = app.tabBars.buttons["My item"]
        XCTAssertTrue(myItem.waitForExistence(timeout: 20))
        myItem.tap()
        XCTAssertTrue(app.staticTexts["Put an item on the line"].waitForExistence(timeout: 10), app.debugDescription)
        let wants = app.tabBars.buttons["Wants"]
        wants.tap()
        let savedPick = app.buttons["Change ranking for " + target]
        if savedPick.exists {
            savedPick.tap()
            app.buttons["Remove"].tap()
            XCTAssertTrue(savedPick.waitForNonExistence(timeout: 15))
        }
        let request = app.textFields["market-wants-request"]
        XCTAssertTrue(request.waitForExistence(timeout: 10))
        if app.buttons["Clear search"].exists { app.buttons["Clear search"].tap() }
        request.tap()
        request.typeText("headphones")
        XCTAssertEqual(request.value as? String, "headphones", app.debugDescription)
        app.buttons["Suggest items"].tap()
        let add = app.buttons["Add " + target + " to picks"]
        XCTAssertTrue(add.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<3 where !add.isHittable { app.swipeUp() }
        add.tap()
        XCTAssertTrue(savedPick.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Save wants"].exists)
        attachScreen(app, name: "Wants saved without an item")
        app.terminate()
        app.launch()
        let restoredHome = app.staticTexts["You’ve found something you like"]
        XCTAssertTrue(restoredHome.waitForExistence(timeout: 20), app.debugDescription)
        let freshWants = app.tabBars.buttons.matching(NSPredicate(format: "label == %@", "Wants")).firstMatch
        XCTAssertTrue(freshWants.waitForExistence(timeout: 10))
        XCTAssertTrue(freshWants.isHittable, app.debugDescription)
        freshWants.tap()
        XCTAssertTrue(freshWants.isSelected, app.debugDescription)
        XCTAssertTrue(app.textFields["market-wants-request"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Change ranking for " + target].waitForExistence(timeout: 15), app.debugDescription)
        attachScreen(app, name: "Restored picks after fresh Wants locator")
    }

    func testConnectAndSaveServerDraft() throws {
        guard let server = ProcessInfo.processInfo.environment["TEST_RUNNER_SWAP_TEST_SERVER_URL"] ?? ProcessInfo.processInfo.environment["SWAP_TEST_SERVER_URL"] else {
            throw XCTSkip("Set SWAP_TEST_SERVER_URL to a local marketplace API.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-swapServerURL", server, "-swapExperience", "marketplace"] + displayArguments
        app.launch()

        let name = app.textFields["marketplace-name"]
        if name.waitForExistence(timeout: 5) {
            name.tap()
            name.typeText("Demo Trader")
            app.buttons["Join marketplace"].tap()
        }

        let myItem = app.tabBars.buttons["My item"]
        XCTAssertTrue(myItem.waitForExistence(timeout: 20), app.debugDescription)
        attachScreen(app, name: "Marketplace Home")
        myItem.tap()
        app.buttons["Offer an item"].tap()
        let title = app.textFields["market-item-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        let itemName = "QA desk lamp " + UUID().uuidString.prefix(6)
        title.tap()
        title.typeText(String(itemName))
        attachScreen(app, name: "Photo first listing editor")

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

    func testPreparedPairOfferIsNotSurfacedWhenDeliveryIsUnavailable() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["SWAP_TEST_SERVER_URL"] ?? environment["TEST_RUNNER_SWAP_TEST_SERVER_URL"],
              (environment["SWAP_TEST_PREPARED_LOOP"] ?? environment["TEST_RUNNER_SWAP_TEST_PREPARED_LOOP"]) == "1" else {
            throw XCTSkip("Requires a saved marketplace session with a pending offer.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-swapServerURL", server, "-swapExperience", "marketplace"] + displayArguments
        app.launch()
        let name = app.textFields["marketplace-name"]
        if name.waitForExistence(timeout: 5) {
            name.tap()
            name.typeText("Courier QA")
            app.buttons["Join marketplace"].tap()
        }
        let review = app.buttons["Review delivery"]
        XCTAssertFalse(review.waitForExistence(timeout: 3), app.debugDescription)
        attachScreen(app, name: "Pair offer not shown")
    }

    func testPreparedHubLoopAcceptsDeliveryTerms() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["SWAP_TEST_SERVER_URL"] ?? environment["TEST_RUNNER_SWAP_TEST_SERVER_URL"],
              (environment["SWAP_TEST_HUB_LOOP"] ?? environment["TEST_RUNNER_SWAP_TEST_HUB_LOOP"]) == "1" else {
            throw XCTSkip("Requires Nina's labelled synthetic custody-hub fixture.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-swapServerURL", server, "-swapExperience", "marketplace"]
        app.launch()
        let name = app.textFields["marketplace-name"]
        if name.waitForExistence(timeout: 5) {
            name.tap()
            name.typeText("Courier Hub QA")
            app.buttons["Join marketplace"].tap()
        }
        let review = app.buttons["Review delivery"]
        XCTAssertTrue(review.waitForExistence(timeout: 20), app.debugDescription)
        attachScreen(app, name: "Three-person swap proposal")
        reveal(review, in: app)
        review.tap()
        XCTAssertTrue(app.staticTexts["Review your delivery"].waitForExistence(timeout: 15), app.debugDescription)
        attachScreen(app, name: "Hub delivery review")
        let fees = app.staticTexts["Delivery and return costs"]
        reveal(fees, in: app)
        XCTAssertTrue(fees.exists)
        let office = app.buttons["delivery-pickup-office"]
        reveal(office, in: app)
        XCTAssertTrue(office.exists, app.debugDescription)
        let fullName = app.textFields["delivery-contact-name"]
        reveal(fullName, in: app)
        fullName.tap()
        fullName.typeText("Courier Hub QA")
        app.buttons["delivery-keyboard-done"].tap()
        let phone = app.textFields["delivery-phone"]
        reveal(phone, in: app)
        phone.tap()
        phone.typeText("+359888123456")
        let keyboardDone = app.buttons["delivery-keyboard-done"]
        XCTAssertTrue(keyboardDone.waitForExistence(timeout: 5), app.debugDescription)
        keyboardDone.tap()
        let terms = app.switches["delivery-terms"]
        reveal(terms, in: app)
        terms.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(terms.value as? String, "1", app.debugDescription)
        let accept = app.buttons["delivery-accept"]
        reveal(accept, in: app)
        XCTAssertTrue(accept.isEnabled, app.debugDescription)
        attachScreen(app, name: "Hub delivery consent ready")
        accept.tap()
        let collecting = app.staticTexts["Getting the swap together"]
        XCTAssertTrue(collecting.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<10 where !collecting.isHittable { app.swipeDown() }
        XCTAssertTrue(collecting.isHittable, app.debugDescription)
        attachScreen(app, name: "Hub delivery collecting")
        XCTAssertFalse(app.textFields["Meeting place"].exists)
    }

    private func attachScreen(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }

}
