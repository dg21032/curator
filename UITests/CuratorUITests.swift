import XCTest

/// Runs the real app on the sample photos. Each test saves pictures when SHOTS names a folder.
final class CuratorUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func start(_ plan: String, used: Int = 0) {
        app.launchArguments = ["-plan", plan, "-used", "\(used)"]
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

    /// Opens a photo and makes sure it's that one on the screen.
    private func open(_ number: Int) {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tile-' AND label BEGINSWITH %@", "Photo \(number) of")).firstMatch.tap()
        let stage = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'stage' AND label BEGINSWITH %@", "Photo \(number) of")).firstMatch
        need(stage, "photo \(number) up close")
        Thread.sleep(forTimeInterval: 1)
        let middle = app.windows.firstMatch.frame.midX
        XCTAssertTrue(stage.frame.minX < middle && stage.frame.maxX > middle, "Another photo opened instead of \(number)")
    }

    private func makeSet(_ kind: String) {
        app.buttons["makeSet"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", kind)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        app.buttons["findSet"].tap()
        if !app.buttons["export"].waitForExistence(timeout: 60) {
            shot("failed-\(kind)", after: 0)
            XCTFail("No set was made for \(kind). On screen: " + app.staticTexts.allElementsBoundByIndex.suffix(12).map(\.label).joined(separator: " | "))
        }
    }

    // iPhone Duo has its toolbar and tabs down the side, outside the usual bars.
    private func back(saving: Bool = true) {
        let button = app.buttons["BackButton"].firstMatch
        (button.exists ? button : app.navigationBars.buttons.firstMatch).tap()
        // A new set asks what to do with it.
        let save = app.alerts["Save this set?"].buttons[saving ? "Save" : "Discard"]
        if save.waitForExistence(timeout: 2) { save.tap() }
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
        if app.buttons["gotIt"].exists { app.buttons["gotIt"].tap() }
        tab("Sets")
        shot("1-no-sets")
        app.buttons["makeSet"].tap()
        shot("2-new-set")
        app.buttons["Cancel"].tap()
        makeSet("Same colors")
        shot("3-set", after: 5)
        // Move the first photo to the end by dragging it.
        let tiles = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tile-'"))
        need(tiles.firstMatch, "the board")
        func number() -> Int { Int(tiles.firstMatch.label.split(separator: " ").last ?? "") ?? 0 }
        let count = number()
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo 1 of'")).firstMatch, last = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Photo \(count) of")).firstMatch
        let moved = first.identifier, end = last.frame
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.01, thenDragTo: last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: 400, thenHoldForDuration: 0.3)
        shot("4-board-moved", after: 1)
        let now = app.descendants(matching: .any).matching(identifier: moved).firstMatch.frame
        XCTAssertEqual(now.midX, end.midX, accuracy: 4, "The photo isn't where it was dropped")
        XCTAssertEqual(now.midY, end.midY, accuracy: 4, "The photo isn't where it was dropped")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: moved).firstMatch.label.hasPrefix("Photo \(count) of"), "The order didn't change")
        app.buttons["undo"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: moved).firstMatch.label.hasPrefix("Photo 1 of"), "Undo didn't put it back")
        // Another photo that fits, by dragging it in.
        let add = app.buttons["addPhotos"]
        need(add, "the button to add photos")
        add.tap()
        let spare = app.descendants(matching: .any).matching(identifier: "spare").firstMatch
        if spare.waitForExistence(timeout: 20) {
            shot("4-spares", after: 2)
            spare.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.01, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: 400, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 1)
            XCTAssertEqual(number(), count + 1, "The photo wasn't added")
        }
        app.buttons["closeTray"].tap()
        // A tap opens a photo, and buttons do what dragging does.
        open(5)
        shot("4-open-5")
        app.buttons["allPhotos"].tap()
        open(1)
        let stage = app.descendants(matching: .any).matching(identifier: "stage").firstMatch
        need(stage, "the photo up close")
        shot("4-open", after: 3)
        app.buttons["action-Later"].tap()
        need(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '2 of'")).firstMatch, "the photo in second place")
        app.buttons["action-Swap"].tap()
        shot("4-swap", after: 2)
        app.buttons["closeTray"].tap()
        app.buttons["allPhotos"].tap()
        // Several at once.
        need(app.buttons["select"], "the Select button")
        let before = number()
        app.buttons["select"].tap()
        tiles.element(boundBy: 0).tap()
        tiles.element(boundBy: 2).tap()
        need(app.staticTexts["2 chosen"], "two chosen photos")
        shot("4-select")
        app.buttons["action-Remove"].tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(number(), before - 2, "They weren't removed together")
        app.buttons["selectDone"].tap()
        app.buttons["undo"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(number(), before, "Undo didn't bring them back")
        // Other photos for the same request, and back.
        let ids = Set((0..<tiles.count).map { tiles.element(boundBy: $0).identifier })
        app.buttons["tryAnother"].firstMatch.tap()
        for _ in 0..<40 where Set((0..<tiles.count).map { tiles.element(boundBy: $0).identifier }) == ids { Thread.sleep(forTimeInterval: 0.5) }
        shot("4-another")
        XCTAssertNotEqual(Set((0..<tiles.count).map { tiles.element(boundBy: $0).identifier }), ids, "The same photos came back")
        app.buttons["undo"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(Set((0..<tiles.count).map { tiles.element(boundBy: $0).identifier }), ids, "Undo didn't bring them back")
        app.buttons["tool-crop"].tap()
        need(stage, "the photo to crop")
        Thread.sleep(forTimeInterval: 2)
        stage.pinch(withScale: 1.8, velocity: 1)
        stage.swipeRight() // must move the photo, not go back
        need(stage, "the editor after a swipe to the right", timeout: 3)
        shot("5-crop")
        app.buttons["tool-style"].tap()
        app.buttons["look-Film"].tap()
        shot("5-style", after: 4)
        app.buttons["look-None"].tap()
        app.buttons["adjust-match"].tap()
        let ruler = app.descendants(matching: .any).matching(identifier: "ruler-match").firstMatch
        need(ruler, "the ruler")
        ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.7)).press(forDuration: 0.01, thenDragTo: ruler.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.7)))
        ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7)).press(forDuration: 0.01, thenDragTo: ruler.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.7)))
        XCTAssertEqual(ruler.value as? String, "100", "The ruler didn't move")
        app.buttons["chooseSource"].tap()
        tiles.element(boundBy: 1).tap()
        shot("5-style-copied", after: 3)
        // One photo with a style of its own.
        open(3)
        app.buttons["adjust-looks"].tap()
        app.buttons["look-Mono"].tap()
        need(app.buttons["sameAsRest"], "the way back to the shared style")
        shot("5-style-one", after: 3)
        app.buttons["allPhotos"].tap()
        shot("5-style-mixed", after: 2)
        app.buttons["tool-caption"].tap()
        shot("6-caption")
        app.buttons["tool-songs"].tap()
        shot("6-songs", after: 5)
        app.buttons["export"].firstMatch.tap()
        app.buttons["Save to Photos"].firstMatch.tap()
        XCTAssertTrue(app.alerts["Saved to your Curator album"].waitForExistence(timeout: 120))
        app.alerts.buttons["Not yet"].tap()
        back()
        for kind in ["Same filter", "Best match"] { makeSet(kind); back() }
        shot("7-sets", after: 4)
        tab("Feed")
        shot("8-feed", after: 4)
        // Choosing posts needs Apple's picker, so the plan is checked with a feed that's already there.
        tab("Profile")
        shot("9-settings")
        app.buttons["how"].tap()
        need(app.buttons["walkthrough"], "the instructions")
        shot("9-how")
    }

    /// Browse shows what Photos knows, and a set made from an album only has photos from it.
    func testASetFromAnAlbum() {
        start("pro")
        tab("Browse")
        let album = app.descendants(matching: .any).matching(identifier: "gallery").matching(NSPredicate(format: "label CONTAINS 'Studio'")).firstMatch
        for _ in 0..<12 where !(album.waitForExistence(timeout: 5) && album.isHittable) {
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
        // Photos that are tapped end up in the set.
        let picks = app.descendants(matching: .any).matching(identifier: "pick")
        picks.element(boundBy: 0).tap(); picks.element(boundBy: 3).tap(); picks.element(boundBy: 6).tap()
        need(app.buttons["Make a set around these 3"], "the button for three photos")
        shot("11-album-picks")
        app.buttons["onlyThese"].tap()
        need(app.buttons["export"], "a set of just those", timeout: 30)
        // The label says how many there are. Counting tiles counts some twice.
        need(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tile-' AND label BEGINSWITH 'Photo 3 of 3'")).firstMatch, "three photos, and only those")
        shot("12-only-these")
        back()
        tab("Browse")
        // One tap is enough, too.
        need(make, "the album again")
        make.tap()
        need(app.buttons["export"], "a set from the album in one tap", timeout: 60)
        back()
        tab("Browse")
        app.buttons["moreOptions"].tap()
        XCTAssertTrue(app.buttons["findSet"].waitForExistence(timeout: 10))
        need(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Studio, 10' OR value CONTAINS 'Studio, 10'")).firstMatch, "where the photos come from")
        app.buttons["findSet"].tap()
        XCTAssertTrue(app.buttons["export"].waitForExistence(timeout: 60), "No set was made from the album")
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
        XCTAssertTrue(app.buttons["export"].waitForExistence(timeout: 60), "No set was made from words")
        shot("14-words-set", after: 3)
        back()
        // Nothing about these photos says waterfall except the picture itself. The simulator comes with a few.
        app.buttons["makeSet"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("waterfall\n")
        app.buttons["findSet"].tap()
        // Two or three waterfalls are too few to be sure, and then the closest photos are offered.
        let closest = app.buttons["closest"]
        for _ in 0..<60 where !app.buttons["export"].exists { if closest.exists { shot("15-closest", after: 0); closest.tap() }; Thread.sleep(forTimeInterval: 1) }
        need(app.buttons["export"], "a set of waterfalls", timeout: 5)
        shot("15-waterfalls", after: 3)
    }

    /// Making sets is free. The fourth one saved in a week opens the Pro page, and saving the same one again doesn't count.
    func testTheFreePlanCountsSaves() {
        start("free", used: 2)
        func save() { app.buttons["export"].firstMatch.tap(); app.buttons["Save to Photos"].firstMatch.tap() }
        makeSet("Same colors")
        for _ in 0..<2 {
            save()
            XCTAssertTrue(app.alerts["Saved to your Curator album"].waitForExistence(timeout: 120))
            app.alerts.buttons["Not yet"].tap()
        }
        back()
        makeSet("Same filter")
        save()
        XCTAssertTrue(app.staticTexts["Curator Pro"].waitForExistence(timeout: 10))
        shot("pro")
    }

    /// Sets go above the feed, in the order that suits their covers.
    func testThePlanForAFeed() {
        app.launchArguments = ["-plan", "pro", "-show", "feed"]
        app.launch()
        let best = app.buttons["bestOrder"]
        need(best, "the plan", timeout: 120)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH 'next to post'")).firstMatch.exists, "Nothing is next")
        shot("17-plan", after: 3)
        best.tap()
        shot("17-plan-arranged")
        XCTAssertTrue(app.buttons["Undo"].exists || app.staticTexts["Already in the best order."].exists)
    }

    /// A vibe is chosen once, shows photos that fit it, and can be changed in Profile.
    func testSettingAVibe() {
        start("pro")
        app.buttons["vibeCard"].tap()
        need(app.buttons["feeling-moody"], "the feelings")
        shot("18-vibe")
        app.buttons["feeling-moody"].tap()
        app.buttons["feeling-nostalgic"].tap()
        app.swipeUp()
        need(app.staticTexts["Closest in your library"], "photos that fit", timeout: 30)
        shot("18-vibe-photos", after: 3)
        app.buttons["setVibe"].tap()
        need(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Moody, Nostalgic'")).firstMatch, "the vibe on the Sets page")
        app.buttons["makeSet"].tap()
        app.buttons["options"].tap()
        need(app.switches["fitVibe"].firstMatch, "the switch for one set")
        shot("18-vibe-new-set")
        app.buttons["findSet"].tap()
        need(app.buttons["export"], "a set that fits", timeout: 60)
        shot("18-vibe-set", after: 3)
        back()
        tab("Profile")
        need(app.buttons["vibe"], "the vibe in Profile")
        shot("18-vibe-profile")
        app.buttons["vibe"].tap()
        need(app.buttons["feeling-moody"], "changing it")
        XCTAssertTrue(app.buttons["feeling-moody"].isSelected)
        app.buttons["feeling-moody"].tap(); app.buttons["feeling-nostalgic"].tap()
        app.buttons["setVibe"].tap() // none, so the other tests start the same way
    }

    /// The guide finds answers and opens what they're about, and the walkthrough goes to the end.
    func testTheGuide() {
        start("pro")
        app.buttons["help"].firstMatch.tap()
        app.buttons["walkthrough"].tap()
        let next = app.buttons["next"]
        need(next, "the walkthrough")
        for (i, title) in ["Pick photos you like", "Get a set that goes together", "Make it yours", "Take it to your post", "See it before you post it"].enumerated() {
            let heading = app.staticTexts[title]
            need(heading, title)
            shot("19-walk-\(i + 1)", after: 1)
            XCTAssertTrue(heading.isHittable, title)
            if i < 4 { next.tap() }
        }
        next.tap()
        need(app.buttons["makeFromThis"], "all photos after the walkthrough")
        app.buttons["help"].firstMatch.tap()
        need(app.navigationBars.staticTexts["Start from photos you like"].firstMatch, "help for this page")
        shot("19-topic")
        app.buttons["Done"].firstMatch.tap()
        back()
        makeSet("Same colors")
        app.buttons["tool-style"].tap()
        app.buttons["editorHelp"].tap()
        need(app.staticTexts["Copy look"].firstMatch, "what Copy look does")
        shot("19-style-help")
        app.buttons["Done"].firstMatch.tap()
        back()
        tab("Profile")
        app.buttons["how"].tap()
        let search = app.searchFields.firstMatch
        need(search, "search in the guide")
        search.tap()
        search.typeText("crop shape")
        need(app.buttons["topic-crop"], "the topic about cropping")
        shot("19-search")
        app.buttons["topic-crop"].tap()
        app.buttons["showMe"].tap()
        need(app.descendants(matching: .any).matching(identifier: "stage").firstMatch, "the crop page")
    }

    /// Nothing is kept without asking, and what's deleted can come back.
    func testSavingAndDeleting() {
        start("pro")
        tab("Sets")
        let cards = app.buttons.matching(identifier: "setCard")
        let before = cards.count
        makeSet("Same colors")
        shot("20-unsaved")
        app.buttons["BackButton"].firstMatch.tap()
        need(app.alerts["Save this set?"], "the question")
        shot("20-save-question", after: 1)
        app.alerts.buttons["Discard"].tap()
        XCTAssertTrue(app.buttons["makeSet"].waitForExistence(timeout: 15))
        tab("Sets")
        XCTAssertEqual(cards.count, before, "A discarded set was kept")
        makeSet("Same colors")
        app.buttons["saveSet"].firstMatch.tap()
        back()
        need(cards.firstMatch, "the saved set")
        let name = cards.firstMatch.label
        app.buttons["selectSets"].firstMatch.tap()
        cards.firstMatch.tap()
        shot("20-select-sets")
        app.buttons["deletePicked"].tap()
        need(app.buttons["undelete"], "Undo")
        shot("20-deleted", after: 0)
        app.buttons["undelete"].tap()
        need(app.buttons.matching(NSPredicate(format: "identifier == 'setCard' AND label == %@", name)).firstMatch, "the set that came back")
    }

    /// Sets are waiting without anyone asking, and opening one keeps it.
    func testSetsAreReady() {
        start("pro")
        let one = app.buttons["ready"].firstMatch
        need(one, "a set that's ready", timeout: 60)
        shot("16-ready", after: 4)
        let before = one.label
        app.buttons["others"].tap()
        // The button is gone while it looks.
        Thread.sleep(forTimeInterval: 2)
        need(app.buttons["others"], "the end of looking for others", timeout: 60)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.alerts.firstMatch.exists, "There were no others")
        XCTAssertNotEqual(one.label, before, "The same set came back")
        shot("16-others", after: 3)
        one.tap()
        XCTAssertTrue(app.buttons["export"].waitForExistence(timeout: 15))
        back()
        XCTAssertTrue(app.buttons["setCard"].waitForExistence(timeout: 10), "It wasn't kept")
    }
}
