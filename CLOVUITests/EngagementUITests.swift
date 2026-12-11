import XCTest

/// Recent searches and long-press menus.
final class EngagementUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--uiTestSampleData", "-appearance.colorScheme", "light", "--uiTestFeedLayout=list"] + arguments
        app.launch()
        return app
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Tapping the bar shows Cancel, Recent and Trending now; a trending tag opens its tag page
    /// and is remembered, a recent can be removed with its x, and Cancel returns to the grid.
    func testSearchRemembersRecentsAndCanClearThem() throws {
        let app = launch()
        app.openExplore()
        let field = app.textFields["search.query"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Search field missing.")
        field.tap()
        XCTAssertTrue(app.buttons["search.cancel"].waitForExistence(timeout: 5), "Cancel missing.")
        // Recents persist per user on the simulator, so start from a clean list.
        if app.buttons["search.clearRecents"].exists { app.buttons["search.clearRecents"].tap() }

        let trendingChip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'trending_'")).firstMatch
        XCTAssertTrue(trendingChip.waitForExistence(timeout: 10), "Trending now missing.")
        attach(app, "1-focused")
        let tagName = trendingChip.label
        trendingChip.tap()

        // The tag opens its page; coming back shows it under Recent.
        let title = app.staticTexts["tagPage.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Tag page did not open")
        XCTAssertEqual(title.label, tagName)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let recent = app.buttons["recent_\(tagName)"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5), "Search was not remembered.")
        attach(app, "2-recent")

        app.buttons["recent.remove_\(tagName)"].tap()
        XCTAssertFalse(recent.exists, "The x did not remove the recent.")
        XCTAssertFalse(app.buttons["search.clearRecents"].exists, "Clear all should hide with no recents.")

        app.buttons["search.cancel"].tap()
        XCTAssertFalse(app.buttons["search.cancel"].exists, "Cancel should leave search.")
        XCTAssertTrue(app.descendants(matching: .any)["explore-tile"].firstMatch.waitForExistence(timeout: 10),
                      "The grid should come back after Cancel.")
    }

    func testFeedPhotosAutoAdvanceAndCanStillBeSwiped() throws {
        let app = launch()
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'feed-post-card' AND label BEGINSWITH 'maya'"))
            .firstMatch
        let carousel = card.descendants(matching: .any)["feed-photo-carousel"].firstMatch
        XCTAssertTrue(carousel.waitForExistence(timeout: 15))
        let firstPhoto = NSPredicate(format: "value == %@", "Photo 1 of 2")
        let secondPhoto = NSPredicate(format: "value == %@", "Photo 2 of 2")
        let automaticAdvance = XCTNSPredicateExpectation(predicate: secondPhoto, object: carousel)
        XCTAssertEqual(XCTWaiter().wait(for: [automaticAdvance], timeout: 8), .completed)

        let automaticWrap = XCTNSPredicateExpectation(predicate: firstPhoto, object: carousel)
        XCTAssertEqual(XCTWaiter().wait(for: [automaticWrap], timeout: 8), .completed)

        carousel.swipeLeft()
        let manualAdvance = XCTNSPredicateExpectation(predicate: secondPhoto, object: carousel)
        XCTAssertEqual(XCTWaiter().wait(for: [manualAdvance], timeout: 3), .completed)

        let unwantedAdvance = XCTNSPredicateExpectation(predicate: firstPhoto, object: carousel)
        unwantedAdvance.isInverted = true
        XCTAssertEqual(XCTWaiter().wait(for: [unwantedAdvance], timeout: 4), .completed,
                       "The selected look should stay in place after a manual swipe.")
    }

    func testFeedHasNoSearchOrFilterHeader() throws {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["feed-post-card"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Search Fit-Checks"].exists)
        XCTAssertFalse(app.textFields["feed.search"].exists)
        XCTAssertFalse(app.buttons["Everyday"].exists)
    }

    /// Explore opens on just a search bar and the photo grid: no title, chips, color dots or Filters.
    func testExploreDefaultStateIsSearchBarAndGrid() throws {
        let app = launch()
        app.openExplore()
        XCTAssertTrue(app.textFields["search.query"].waitForExistence(timeout: 10), "Search field missing.")
        XCTAssertTrue(app.descendants(matching: .any)["explore-tile"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["explore.filters"].exists, "Filters button should be gone")
        XCTAssertFalse(app.buttons["explore.chip.popular"].exists, "occasion chips should be gone")
        XCTAssertFalse(app.staticTexts["Explore"].exists, "Explore title should be gone")
        attach(app, "explore-default")
    }

    /// A Try instead chip runs that search, replacing the one that came back empty.
    func testExploreEmptyStateSuggestionRunsANewSearch() throws {
        let app = launch()
        app.openExplore()
        let field = app.textFields["search.query"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("zzzz-nothing")
        let headline = app.staticTexts["search.noResults.headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 10), "no empty state for a search with no results")
        XCTAssertTrue(headline.label.contains("zzzz-nothing"), "the empty state should name the search")
        let suggestion = app.buttons["search.noResults.suggestion_Brunch"]
        XCTAssertTrue(suggestion.exists, "no Try instead suggestions")
        let popular = app.descendants(matching: .any)["search.popularNow"]
        XCTAssertTrue(popular.waitForExistence(timeout: 10), "no Popular right now under the empty results")
        XCTAssertTrue(popular.descendants(matching: .any)["explore-tile"].firstMatch.waitForExistence(timeout: 10),
                      "Popular right now should show looks")
        attach(app, "explore-no-results")
        suggestion.tap()
        XCTAssertEqual(field.value as? String, "Brunch", "the chip should replace the search")
    }

    /// Typing shows Top / People / Tags / Looks. A person opens their profile and is
    /// remembered under Recent.
    func testTypingShowsResultTabsAndRemembersPeople() throws {
        let app = launch()
        app.openExplore()
        let field = app.textFields["search.query"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        if app.buttons["search.clearRecents"].exists { app.buttons["search.clearRecents"].tap() }
        field.typeText("maya")
        for tab in ["top", "people", "tags", "looks"] {
            XCTAssertTrue(app.buttons["search.tab.\(tab)"].waitForExistence(timeout: 5), "\(tab) tab missing")
        }
        app.buttons["search.tab.people"].tap()
        let maya = app.buttons["search.person_MAYA0002"]
        XCTAssertTrue(maya.waitForExistence(timeout: 10), "People search did not find maya.chen")
        attach(app, "search-people")
        maya.tap()

        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10), "Profile did not open")
        back.tap()
        app.buttons["Clear search"].tap()
        XCTAssertTrue(app.buttons["recent_MAYA0002"].waitForExistence(timeout: 5), "Person not remembered in Recent")
    }

    /// The Tags tab shows look counts; a tag opens its page with a count, a Popular / Newest
    /// toggle and the grid.
    func testTagsTabShowsCountsAndOpensTagPage() throws {
        let app = launch()
        app.openExplore()
        let field = app.textFields["search.query"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("wor")
        app.buttons["search.tab.tags"].tap()
        let work = app.buttons["search.tag_work"]
        XCTAssertTrue(work.waitForExistence(timeout: 10), "Tags tab did not list Work")
        XCTAssertTrue(work.label.hasPrefix("Work · "), "tag row should show its look count, got \(work.label)")
        attach(app, "search-tags")
        work.tap()

        let title = app.staticTexts["tagPage.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Tag page did not open")
        XCTAssertEqual(title.label, "Work")
        XCTAssertTrue(app.staticTexts["tagPage.count"].exists, "Tag page should show its look count")
        XCTAssertTrue(app.descendants(matching: .any)["explore-tile"].firstMatch.waitForExistence(timeout: 10))
        let newest = app.buttons["Newest"]
        XCTAssertTrue(newest.exists, "Popular / Newest toggle missing")
        newest.tap()
        XCTAssertTrue(newest.isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["explore-tile"].firstMatch.waitForExistence(timeout: 10))
        attach(app, "tag-page")
    }

    func testExploreTilesHaveMatchingDimensions() throws {
        let app = launch()
        app.openExplore()
        let tiles = app.descendants(matching: .any).matching(identifier: "explore-tile")
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(tiles.count, 2)
        let first = tiles.element(boundBy: 0).frame
        let second = tiles.element(boundBy: 1).frame
        XCTAssertEqual(first.width, second.width, accuracy: 1)
        XCTAssertEqual(first.height, second.height, accuracy: 1)
        XCTAssertEqual(first.minY, second.minY, accuracy: 1)
    }

    func testLongPressOnACardOffersShareReportAndBlock() throws {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["feed-post-card"].firstMatch.waitForExistence(timeout: 15))
        let card = app.otherElements.matching(NSPredicate(format: "label ENDSWITH %@", "’s Fit-Check")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "No Fit-Check card on the feed.")
        // The photos are for press-and-hold voting, so the menu lives on the author row under the photo.
        let posterName = card.label.replacingOccurrences(of: "’s Fit-Check", with: "")
        let authorName = card.staticTexts[posterName].firstMatch
        XCTAssertTrue(authorName.waitForExistence(timeout: 5), "No author name on the card.")
        authorName.press(forDuration: 1.2)

        XCTAssertTrue(app.buttons["Copy link"].waitForExistence(timeout: 5), "Long-press menu did not open.")
        XCTAssertTrue(app.buttons["Report"].exists, "Report missing from the menu.")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Block '")).firstMatch.exists, "Block missing.")
        attach(app, "3-context-menu")
    }

    /// Report and Block must be reachable without knowing about the long press.
    func testVisibleMoreButtonOffersShareReportAndBlock() throws {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["feed-post-card"].firstMatch.waitForExistence(timeout: 15))
        let more = app.buttons["feed-more-button"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "No visible more-options button on the feed card.")
        more.tap()

        XCTAssertTrue(app.buttons["Copy link"].waitForExistence(timeout: 5), "More menu did not open.")
        XCTAssertTrue(app.buttons["Report"].exists, "Report missing from the more menu.")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Block '")).firstMatch.exists, "Block missing.")
        attach(app, "3b-more-menu")
    }

    /// The redesigned vote screen hides the total until the viewer votes: holding
    /// the centre photo casts the vote, shows Undo, and reveals the count.
    /// A thin feed ends with an invite card; "Find friends" opens the Friends screen.
    func testThinFeedEndsWithAnInviteThatOpensFriends() throws {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["feed-post-card"].firstMatch.waitForExistence(timeout: 15))
        let card = app.descendants(matching: .any)["feed-invite-card"].firstMatch
        var swipes = 0
        while !card.isHittable && swipes < 12 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(card.exists, "no invite card at the end of the sample feed")
        XCTAssertTrue(app.descendants(matching: .any)["feed-invite-share"].firstMatch.exists, "no Invite friends button")
        attach(app, "invite-card")

        app.buttons["feed-invite-find"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Friends"].firstMatch.waitForExistence(timeout: 5), "Find friends did not open Friends")
    }

    func testVotingRevealsTheResult() throws {
        let app = launch()
        XCTAssertTrue(app.descendants(matching: .any)["feed-post-card"].firstMatch.waitForExistence(timeout: 15))
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'feed-post-card' AND label BEGINSWITH 'maya'")).firstMatch
        var attempts = 0
        while !card.exists && attempts < 6 { app.swipeUp(); attempts += 1 }
        XCTAssertTrue(card.waitForExistence(timeout: 10), "No Fit-Check card on the feed.")
        let carousel = card.descendants(matching: .any)["feed-photo-carousel"].firstMatch
        XCTAssertTrue(carousel.waitForExistence(timeout: 5), "No photo carousel on the card.")
        carousel.tap()
        XCTAssertTrue(app.descendants(matching: .any)["voteFanScreen"].waitForExistence(timeout: 10), "Vote screen did not open.")

        // Before voting the chip reads "Vote #" with no count.
        let chip = app.descendants(matching: .any)["voteFanTotalChip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "Vote total chip missing.")
        XCTAssertNil(chip.label.rangeOfCharacter(from: .decimalDigits), "Count was visible before voting: \(chip.label)")
        attach(app, "4-reveal-start")

        let fan = app.descendants(matching: .any)["voteFan"]
        XCTAssertTrue(fan.waitForExistence(timeout: 5), "Photo fan missing.")
        fan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 5), "No Undo toast after holding to vote.")

        // Once voted, the count is revealed and exposed to accessibility.
        let revealed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label MATCHES '.*[0-9].*'"), object: chip)
        XCTAssertEqual(XCTWaiter().wait(for: [revealed], timeout: 5), .completed, "Result never revealed after voting.")
        attach(app, "5-reveal-after")
    }
}
