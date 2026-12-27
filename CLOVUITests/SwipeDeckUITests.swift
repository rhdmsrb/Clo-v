import XCTest

/// Offline sample-data walk of the swipe-to-vote deck on Home. The first card is Maya's
/// live post, which the sample viewer has not voted on yet.
final class SwipeDeckUITests: XCTestCase {
    private static let launchArguments = ["--uiTestSampleData", "--uiTestFeedLayout=deck"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testSwipeRightVotesAndUndoBringsTheCardBack() {
        let app = launch()
        let card = topCard(in: app)
        XCTAssertTrue(card.label.hasPrefix("maya"), "Maya's post should lead the deck: \(card.label)")
        attach(app, name: "deck-01-first-card")

        swipe(card, toRight: true)
        let toast = app.descendants(matching: .any)["feed-deck-toast"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "no toast after voting")
        XCTAssertTrue(app.staticTexts["Voted Look 1"].exists, "the toast should name the voted look")
        XCTAssertFalse(topCard(in: app).label.hasPrefix("maya"), "the voted card should have left the deck")
        attach(app, name: "deck-02-after-vote")

        app.buttons["feed-deck-undo"].tap()
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        XCTAssertTrue(topCard(in: app).label.hasPrefix("maya"), "Undo should bring Maya's card back")
        let results = app.descendants(matching: .any)["feed-vote-results"].firstMatch
        XCTAssertTrue(results.waitForNonExistence(timeout: 5), "Undo should take the vote back")
    }

    func testSwipeLeftSkipsWithoutVoting() {
        let app = launch()
        let card = topCard(in: app)
        let first = card.label
        swipe(card, toRight: false)
        XCTAssertTrue(app.staticTexts["Skipped"].waitForExistence(timeout: 5), "no Skipped toast")
        XCTAssertNotEqual(topCard(in: app).label, first, "the skipped card should have left the deck")
    }

    func testRightSideTapShowsTheNextLook() {
        let app = launch()
        let card = topCard(in: app)
        let photo = card.descendants(matching: .any)["feed-photo-carousel"].firstMatch
        XCTAssertTrue(photo.exists)
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        // The vote choice follows the look on screen.
        swipe(card, toRight: true)
        XCTAssertTrue(app.staticTexts["Voted Look 2"].waitForExistence(timeout: 5), "the vote should go to Look 2")
    }

    func testLayoutToggleSwitchesToTheListAndBack() {
        let app = launch()
        _ = topCard(in: app)
        let toggle = app.buttons["feed.layout-toggle"]
        toggle.tap()
        XCTAssertTrue(app.descendants(matching: .any)["home.greeting"].waitForExistence(timeout: 5), "list header missing")
        app.buttons["feed.layout-toggle"].tap()
        XCTAssertTrue(app.buttons["feed.audience.following"].waitForExistence(timeout: 5), "deck header missing")
    }

    // MARK: - Helpers

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += Self.launchArguments
        app.launch()
        return app
    }

    private func topCard(in app: XCUIApplication) -> XCUIElement {
        let card = app.descendants(matching: .any)["feed-post-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "no card on top of the deck")
        return card
    }

    private func swipe(_ card: XCUIElement, toRight: Bool) {
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        let end = card.coordinate(withNormalizedOffset: CGVector(dx: toRight ? 1.4 : -0.4, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
