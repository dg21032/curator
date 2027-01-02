import XCTest

/// Runs the real app on the sample photos. Each test saves pictures when SHOTS names a folder.
final class CuratorUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func start(_ plan: String) {
        app.launchArguments = ["-plan", plan]
        app.launch()
        XCTAssertTrue(app.buttons["makeSet"].waitForExistence(timeout: 60))
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: app.buttons["makeSet"])
        wait(for: [ready], timeout: 300)
    }

    private func shot(_ name: String, after seconds: TimeInterval = 2) {
        Thread.sleep(forTimeInterval: seconds)
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    /// Saves what's on the page as text when something is missing.
    private func need(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 15) {
        if element.waitForExistence(timeout: timeout) { return }
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] { try? app.debugDescription.write(toFile: folder + "/missing-\(name.suffix(18).filter(\.isLetter)).txt", atomically: true, encoding: .utf8) }
        XCTFail("Missing: \(what)")
    }

    private func makeSet(_ kind: String) {
        app.buttons["makeSet"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", kind)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        app.buttons["findSet"].tap()
        if !app.buttons["save"].waitForExistence(timeout: 60) {
            shot("failed-\(kind)", after: 0)
            XCTFail("No set was made for \(kind). On screen: " + app.staticTexts.allElementsBoundByIndex.suffix(12).map(\.label).joined(separator: " | "))
        }
    }

    // iPhone Duo has its toolbar and tabs down the side, outside the usual bars.
    private func back() {
        let button = app.buttons["BackButton"].firstMatch
        (button.exists ? button : app.navigationBars.buttons.firstMatch).tap()
        XCTAssertTrue(app.buttons["makeSet"].waitForExistence(timeout: 15))
    }
    private func tab(_ name: String) {
        let button = app.tabBars.buttons[name]
        (button.exists ? button : app.buttons[name].firstMatch).tap()
    }

    /// Make a set, swap a photo, match the edit and save it to Photos.
    func testASetFromStartToFinish() {
        start("pro")
        shot("1-empty", after: 3)
        app.buttons["makeSet"].tap()
        shot("2-new-set")
        app.buttons["Cancel"].tap()
        makeSet("Color")
        shot("3-set", after: 5)
        app.buttons["swap"].tap()
        let other = app.buttons["alternative"].firstMatch
        if other.waitForExistence(timeout: 20) {
            shot("4-swap", after: 3)
            other.tap()
        } else {
            shot("4-swap-none")
            app.buttons["Cancel"].tap()
        }
        app.swipeUp()
        shot("5-set-details", after: 6)
        let slider = app.sliders["matchEdit"]
        if slider.exists, slider.isHittable { slider.adjust(toNormalizedSliderPosition: 1) }
        app.swipeUp()
        shot("6-songs", after: 4)
        app.buttons["save"].tap()
        XCTAssertTrue(app.alerts["Saved to your Curator album"].waitForExistence(timeout: 120))
        app.alerts.buttons["Not yet"].tap()
        back()
        for kind in ["Edit", "Best match"] { makeSet(kind); back() }
        shot("7-sets", after: 4)
        tab("Feed")
        shot("8-feed", after: 4)
        tab("Settings")
        shot("9-settings")
    }

    /// Browse shows what Photos knows, and a set made from an album only has photos from it.
    func testASetFromAnAlbum() {
        start("pro")
        tab("Browse")
        let album = app.descendants(matching: .any).matching(identifier: "gallery").matching(NSPredicate(format: "label CONTAINS 'Studio'")).firstMatch
        for _ in 0..<5 where !(album.waitForExistence(timeout: 5) && album.isHittable) {
            let page = app.scrollViews.firstMatch
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7)).press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.15)))
        }
        need(album, "the Studio album")
        shot("10-browse")
        XCTAssertTrue(app.staticTexts["Trips"].exists || app.staticTexts["Albums"].exists)
        album.tap()
        let make = app.buttons["makeFromThis"]
        XCTAssertTrue(make.waitForExistence(timeout: 15))
        shot("11-album", after: 3)
        make.tap()
        XCTAssertTrue(app.buttons["findSet"].waitForExistence(timeout: 10))
        need(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Studio, 10' OR value CONTAINS 'Studio, 10'")).firstMatch, "where the photos come from")
        app.buttons["findSet"].tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 60), "No set was made from the album")
        shot("12-album-set", after: 3)
    }

    /// Words decide which photos can be in a set, and words that fit nothing don't make one.
    func testASetFromWords() {
        start("pro")
        app.buttons["makeSet"].tap()
        let field = app.descendants(matching: .any).matching(identifier: "wish").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("green giraffes in 1999\n")
        app.buttons["findSet"].tap()
        need(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No photos fit'")).firstMatch, "the message that nothing fits", timeout: 30)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["makeSet"].waitForExistence(timeout: 10))
        app.buttons["makeSet"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("black and white\n")
        need(app.staticTexts["Looking for: black and white"], "what was understood")
        shot("13-words")
        app.buttons["findSet"].tap()
        XCTAssertTrue(app.buttons["save"].waitForExistence(timeout: 60), "No set was made from words")
        shot("14-words-set", after: 3)
        back()
        // Nothing about these photos says waterfall except the picture itself. The simulator comes with a few.
        app.buttons["makeSet"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("waterfall\n")
        app.buttons["findSet"].tap()
        need(app.buttons["save"], "a set of waterfalls", timeout: 60)
        shot("15-waterfalls", after: 3)
    }

    /// The free plan stops at 3 sets a week and opens the Pro page.
    func testTheFreePlanStopsAtThree() {
        start("free")
        for kind in ["Color", "Edit", "Best match"] {
            makeSet(kind)
            back()
        }
        app.buttons["makeSet"].tap()
        XCTAssertTrue(app.staticTexts["Curator Pro"].waitForExistence(timeout: 10))
        shot("pro")
    }
}
