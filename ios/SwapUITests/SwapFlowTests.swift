import XCTest

/// Drives the real app end to end: onboarding, offer, wants, find, accept, handover, completed,
/// plus the decline and no-match paths. Saves screenshots to $SHOT_DIR when set
/// (pass TEST_RUNNER_SHOT_DIR to xcodebuild).
@MainActor
final class SwapFlowTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-freshInstall"]
        // Screenshots of the proposal use a rest frame of the loop animation.
        if name.contains("testHappyPath") { app.launchArguments += ["-ringTime", "6.2"] }
        app.launch()
    }

    // MARK: Helpers

    func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SHOT_DIR"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    @discardableResult
    func wait(_ element: XCUIElement, _ timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element.waitForExistence(timeout: timeout)
        if !found { shot("fail-\(line)"); print(app.debugDescription.prefix(6000)) }
        XCTAssertTrue(found, "Missing: \(element)", file: file, line: line)
        return element
    }

    func button(startingWith prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    func onboard(shots: Bool) {
        let cont = wait(app.buttons["Continue"])
        pause(2.6)
        if shots { shot("01-onboarding") }
        cont.tap(); pause(2.4)
        if shots { shot("02-onboarding-loop") }
        cont.tap(); pause(1.2)
        if shots { shot("03-onboarding-consent") }
        cont.tap(); pause(0.8)
        app.buttons["Burgas Free University"].tap()
        let name = wait(app.textFields["Display name"])
        name.tap()
        name.typeText("Velin\n")
        pause(0.6)
        if shots { shot("04-onboarding-setup") }
        app.buttons["Begin swapping"].tap()
        wait(app.tabBars.buttons["Discover"])
        pause(1.0)
    }

    func pick(_ search: String, titlePrefix: String, shots: Bool) {
        app.tabBars.buttons["Discover"].tap()
        if shots { pause(0.8); shot("05-discover") }
        let field = wait(app.searchFields.firstMatch)
        field.tap()
        field.typeText(search)
        pause(0.8)
        wait(button(startingWith: titlePrefix)).tap()
        let take = wait(app.buttons["I'd take this"])
        pause(0.8)
        if shots { shot("06-item-detail") }
        take.tap()
        wait(app.buttons["In your picks"])
        pause(0.5)
        app.buttons["Close"].firstMatch.tap()
        pause(0.6)
        // Leave search so the tab bar is reachable again.
        for _ in 0..<2 where app.keyboards.count > 0 || app.searchFields.firstMatch.value as? String == search {
            let close = app.buttons["Close"].firstMatch
            if close.exists { close.tap() } else { app.buttons["Cancel"].firstMatch.tap() }
            pause(0.6)
        }
    }

    func offerTechItem(shots: Bool) {
        app.tabBars.buttons["My item"].tap()
        if shots { pause(0.8); shot("08-my-item-empty") }
        wait(app.buttons["Enter details without a photo"]).tap()
        let title = wait(app.textFields["Add a title"])
        title.tap()
        title.typeText("Logitech MX Anywhere 3 mouse\n")
        let tech = wait(app.buttons["offer-category-tech"])
        for _ in 0..<3 where !tech.isHittable { app.swipeUp() }
        XCTAssertTrue(tech.isHittable, app.debugDescription)
        tech.tap()
        XCTAssertTrue(tech.isSelected, app.debugDescription)
        if shots { pause(0.5); shot("09-offer-editor") }
        app.buttons["Review"].tap()
        wait(button(startingWith: "These facts are accurate")).tap()
        if shots { pause(0.6); shot("10-offer-review") }
        app.buttons["Publish"].tap()
        wait(app.buttons["Withdraw item"])
        pause(0.8)
        if shots { shot("11-my-item") }
    }

    func findSwap() {
        app.tabBars.buttons["Swaps"].tap()
        wait(app.buttons["Find my swap"]).tap()
    }

    // MARK: Flows

    func testHomeGuidesFirstSwap() {
        onboard(shots: false)

        app.tabBars.buttons["Home"].tap()
        wait(app.buttons["Offer an item"]).tap()
        wait(app.buttons["Enter details without a photo"])

        offerTechItem(shots: false)
        app.tabBars.buttons["Home"].tap()
        wait(app.buttons["Choose items"]).tap()
        XCTAssertTrue(app.navigationBars["Wants"].waitForExistence(timeout: 10))

        pick("skate", titlePrefix: "Street skateboard", shots: false)
        app.tabBars.buttons["Home"].tap()
        wait(app.buttons["Find my swap"]).tap()
        wait(app.buttons["Accept swap"], 20)
    }

    func testHappyPath() {
        onboard(shots: true)
        pick("skate", titlePrefix: "Street skateboard", shots: true)

        // Wants: natural language → suggestions (not added, keeps the loop deterministic)
        app.tabBars.buttons["Wants"].tap()
        let field = wait(app.descendants(matching: .any).matching(identifier: "wantsRequest").firstMatch)
        field.tap()
        field.typeText("something for my desk, compact")
        app.buttons["Suggest"].tap()
        let added = button(startingWith: "Add ")
        _ = added.waitForExistence(timeout: 20)
        pause(1.0)
        shot("07-wants")

        offerTechItem(shots: true)

        app.tabBars.buttons["Swaps"].tap()
        pause(0.8)
        shot("12-swaps-ready")
        app.buttons["Find my swap"].tap()
        pause(0.5)
        shot("13-swaps-searching")
        let accept = wait(app.buttons["Accept swap"], 10)
        pause(1.2)
        for f in ["a", "b", "c"] { shot("motion-ring-\(f)"); pause(0.12) }
        pause(0.4)
        shot("14-proposal")
        app.swipeUp(); pause(0.6)
        shot("15-proposal-details")
        accept.tap()
        pause(1.0)
        shot("16-proposal-accepted")

        // Test participants answer in 2–6 s, handover opens 2 s after confirmation.
        let screen = wait(button(startingWith: "Open Martin"), 30)
        pause(1.0)
        shot("17-handover")
        app.swipeUp(); pause(0.5)
        shot("17b-handover-get")
        screen.tap()
        let codeEl = wait(app.otherElements["simulatedCode"])
        pause(0.8)
        shot("18-simulated-giver-screen")
        let code = (codeEl.value as? String) ?? ""
        app.buttons["Close"].firstMatch.tap()
        pause(0.6)
        let entry = app.textFields["Handover code, four digits"]
        // Two wrong codes: the remaining-tries message must show and stay.
        let wrongCode = code == "0000" ? "1111" : "0000"
        for _ in 0..<2 {
            entry.tap()
            entry.typeText(wrongCode)
            app.buttons["Confirm received"].tap()
            pause(0.6)
        }
        wait(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'tries left'")).firstMatch, 5)
        shot("18a-handover-wrong-code")
        entry.tap()
        entry.typeText(code)
        pause(0.6)
        shot("18b-handover-code")
        app.buttons["Confirm received"].tap()
        wait(app.staticTexts["Swapped."], 40)
        pause(2.0)
        shot("19-completed")

        app.tabBars.buttons["Home"].tap()
        app.buttons["Activity"].firstMatch.tap()
        pause(1.0)
        shot("20-activity")
        app.swipeDown(velocity: .fast)
        pause(0.6)

        app.tabBars.buttons["Discover"].tap()
        app.buttons["Profile and settings"].firstMatch.tap()
        pause(1.0)
        shot("21-profile")
    }

    func testDeclinePath() {
        onboard(shots: false)
        pick("vinyl", titlePrefix: "Pink Floyd", shots: false)
        offerTechItem(shots: false)
        findSwap()
        wait(app.buttons["Accept swap"], 10).tap()
        // Viktor (test participant) always declines.
        wait(app.staticTexts["Viktor (test participant) declined"], 30)
        pause(1.0)
        shot("22-declined")
    }

    func testUserDeclines() {
        onboard(shots: false)
        pick("skate", titlePrefix: "Street skateboard", shots: false)
        offerTechItem(shots: false)
        findSwap()
        wait(app.buttons["Decline"], 10).tap()
        wait(app.buttons["Decline swap"]).tap()
        wait(app.staticTexts["You declined"], 10)
        pause(0.8)
        shot("23-you-declined")
    }

    func testNoMatchThenUnblock() {
        onboard(shots: false)
        pick("camera", titlePrefix: "Fujifilm", shots: false)
        offerTechItem(shots: false)
        findSwap()
        wait(app.staticTexts["No loop yet"], 10)
        pause(1.5)
        shot("24-no-match")
        app.swipeUp(); pause(0.6)
        shot("24b-no-match-unblockers")
        let add = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add '")).firstMatch
        if add.waitForExistence(timeout: 5) {
            add.tap()
            wait(app.buttons["Accept swap"], 10)
            pause(1.5)
            shot("25-unblocked-proposal")
        }
    }

    func testPhotoDraft() {
        onboard(shots: false)
        app.tabBars.buttons["My item"].tap()
        wait(app.buttons["Choose a photo"]).tap()
        pause(2.5)
        // System photo picker runs out of process; tap the second photo in the first grid row.
        for _ in 0..<3 where !app.buttons["Review"].waitForExistence(timeout: 4) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        }
        wait(app.buttons["Review"], 15)
        pause(0.4)
        shot("26-offer-drafting")
        pause(6)
        shot("27-offer-draft")
    }

    /// Frame-exact frames of the loop animation (DEBUG `-ringTime` freezes the timeline).
    func testRingFrames() {
        for t in ["0.62", "0.75", "0.95", "1.7"] {
            app.terminate()
            app.launchArguments = ["-freshInstall", "-ringTime", t]
            app.launch()
            wait(app.buttons["Continue"]).tap()
            pause(1.0)
            shot("motion-frame-\(t)")
        }
    }
}
