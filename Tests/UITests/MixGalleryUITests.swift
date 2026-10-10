import XCTest

/// Runs the real app in the simulator against Tests/mock_server.py (same response shapes as the live server).
final class MixGalleryUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: helpers

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-server", "http://127.0.0.1:8899", "-columns", "3", "-thumbShape", "tall",
                               "-slideshowSecs", "1", "-sendToPC", "NO"] + extra
        app.launch()
    }

    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func need(_ e: XCUIElement, _ what: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) {
        if !e.waitForExistence(timeout: timeout) {
            shot("MISSING " + what)
            XCTFail("missing: " + what, file: file, line: line)
        }
    }

    private var grid: XCUIElement { app.collectionViews["grid"] }

    private func openSidebar() {
        let handle = el("sidebar-handle")
        need(handle, "sidebar handle")
        handle.tap()
        need(el("side-albums"), "sidebar opened")
    }

    private func openAlbum(_ name: String = "frontal pinup") {
        openSidebar()
        el("side-albums").tap()
        let row = el("side-row-" + name)
        need(row, "album row " + name)
        row.tap()
        need(grid.cells.firstMatch, "grid cells for " + name)
    }

    private func countLabel() -> String {
        let c = el("grid-count")
        _ = c.waitForExistence(timeout: 15)
        return c.label
    }

    private func waitCount(_ expected: String, timeout: TimeInterval = 20) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if el("grid-count").exists, el("grid-count").label == expected { return true }
            usleep(300_000)
        }
        return false
    }

    // MARK: tests

    /// The server address must default to the real URL, including when an older build saved an empty value.
    func test01_ServerURLDefault() {
        app = XCUIApplication()
        app.launchArguments = ["-server", ""]
        app.launch()
        let handle = el("sidebar-handle")
        need(handle, "sidebar handle")
        handle.tap()
        need(el("side-settings"), "settings gear")
        el("side-settings").tap()
        let field = el("settings-server")
        need(field, "server field")
        XCTAssertEqual(field.value as? String, "http://192.168.1.4:8899")
        shot("01 settings default url")
    }

    /// Edge swipe opens the sidebar; tapping a tag filters the grid to it.
    func test02_EdgeSwipeAndTagFilter() {
        launch()
        need(el("sidebar-handle"), "sidebar handle")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        need(el("side-tags"), "sidebar opened by edge swipe")
        el("side-tags").tap()
        let row = el("side-row-oral")
        need(row, "tag row oral")
        shot("02 sidebar tags")
        row.tap()
        need(grid.cells.firstMatch, "grid after tag tap")
        XCTAssertTrue(app.navigationBars.staticTexts["# oral"].waitForExistence(timeout: 10), "title should be the tag")
        XCTAssertTrue(waitCount("200 / 450"), "oral across 3 albums = 450, got \(countLabel())")
        shot("02 tag grid")
    }

    /// Paging loads more rows; thumbnail shape is adjustable (portrait vs square).
    func test03_PagingAndThumbShapes() {
        launch(["-columns", "8"])
        openAlbum()
        XCTAssertTrue(waitCount("200 / 450"), "first page, got \(countLabel())")
        for _ in 0..<25 {
            if el("grid-count").label != "200 / 450" { break }
            grid.swipeUp(velocity: .fast)
        }
        XCTAssertNotEqual(el("grid-count").label, "200 / 450", "scrolling should load the next page")
        shot("03 after paging")

        app.terminate()
        launch()
        openAlbum()
        let tall = grid.cells.firstMatch.frame
        XCTAssertEqual(Double(tall.height / tall.width), 1.5, accuracy: 0.08, "default tile is 2:3")
        shot("03 tall tiles")
        el("toolbar-shape").tap()
        let sq = app.buttons["Square (crop)"]
        need(sq, "shape menu item")
        sq.tap()
        sleep(1)
        let square = grid.cells.firstMatch.frame
        XCTAssertEqual(Double(square.height / square.width), 1.0, accuracy: 0.08, "square tile")
        shot("03 square tiles")
        el("toolbar-shape").tap()
        let fit = app.buttons["Full image (no crop)"]
        need(fit, "fit menu item")
        fit.tap()
        sleep(1)
        shot("03 fit tiles")
    }

    /// Filters: pose and meta labels are separate sections; include then exclude change the result count.
    func test04_FiltersIncludeExclude() {
        launch()
        openAlbum()
        XCTAssertTrue(waitCount("200 / 450"))
        el("toolbar-filters").tap()
        need(el("tag-oral"), "tag row in filter sheet")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'Pose labels'")).firstMatch.exists,
                      "pose labels section")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'Meta labels'")).firstMatch.exists,
                      "meta labels section")
        XCTAssertTrue(el("tag-added to collection").exists, "meta label listed")
        shot("04 filter sheet")
        el("tag-oral").tap()                       // include
        el("filter-apply").tap()
        XCTAssertTrue(waitCount("150 / 150"), "include oral -> 150, got \(countLabel())")
        shot("04 include oral")

        el("toolbar-filters").tap()
        need(el("tag-oral"), "tag row again")
        el("tag-oral").tap()                       // include -> exclude
        el("filter-apply").tap()
        XCTAssertTrue(waitCount("200 / 300"), "exclude oral -> 300, got \(countLabel())")
        shot("04 exclude oral")

        el("toolbar-filters").tap()
        need(el("filter-clear"), "clear all")
        el("filter-clear").tap()
        el("filter-apply").tap()
        XCTAssertTrue(waitCount("200 / 450"), "cleared -> 450, got \(countLabel())")
    }

    /// Multi-select with batch actions; the rating must reach the server (verified after a relaunch).
    func test05_SelectionAndBatchRate() {
        launch()
        openAlbum()
        el("toolbar-select").tap()
        need(el("batch-bar"), "batch bar")
        let cells = grid.cells
        cells.element(boundBy: 0).tap()
        cells.element(boundBy: 1).tap()
        cells.element(boundBy: 2).tap()
        XCTAssertEqual(el("batch-count").label, "3 selected")
        shot("05 three selected")
        el("batch-Rate").tap()
        let four = app.buttons["★★★★"]
        need(four, "rate menu item")
        four.tap()
        let toast = el("grid-toast")
        need(toast, "batch toast")
        let done = NSPredicate(format: "label CONTAINS 'done'")
        expectation(for: done, evaluatedWith: toast)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(toast.label.contains("3 done"), "toast: \(toast.label)")
        shot("05 rated")
        el("batch-Done").tap()

        // fresh process: stars can only come back from the server
        app.terminate()
        launch()
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-star-4"), "viewer stars")
        let star = el("viewer-star-4")
        let on = NSPredicate(format: "value == 'on'")
        expectation(for: on, evaluatedWith: star)
        waitForExpectations(timeout: 15)
        XCTAssertEqual(el("viewer-star-5").value as? String, "off")
        shot("05 stars persisted")
    }

    /// Viewer: filmstrip, star rating, favorite, slideshow auto-advance, swipe down to close.
    func test06_ViewerFilmstripRatingSlideshow() {
        launch()
        openAlbum("ass pinup")
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-close"), "viewer")
        need(app.collectionViews["viewer-filmstrip"], "filmstrip")
        XCTAssertTrue(app.collectionViews["viewer-filmstrip"].cells.count > 3, "filmstrip has thumbs")
        XCTAssertTrue(app.staticTexts["ass000.png"].waitForExistence(timeout: 10), "filename shown")
        shot("06 viewer")

        el("viewer-star-3").tap()
        let star = el("viewer-star-3")
        expectation(for: NSPredicate(format: "value == 'on'"), evaluatedWith: star)
        waitForExpectations(timeout: 10)
        el("viewer-fav").tap()
        expectation(for: NSPredicate(format: "value == 'on'"), evaluatedWith: el("viewer-fav"))
        waitForExpectations(timeout: 10)
        shot("06 rated and fav")

        // filmstrip tap jumps
        app.collectionViews["viewer-filmstrip"].cells.element(boundBy: 2).tap()
        XCTAssertTrue(app.staticTexts["ass002.png"].waitForExistence(timeout: 10), "filmstrip jump")

        // slideshow advances on its own (1 s interval)
        el("viewer-play").tap()
        let moved = NSPredicate { _, _ in !self.app.staticTexts["ass002.png"].exists }
        expectation(for: moved, evaluatedWith: nil)
        waitForExpectations(timeout: 12)
        shot("06 slideshow running")
        el("viewer-play").tap()

        // swipe down closes
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        top.press(forDuration: 0.05, thenDragTo: bottom)
        XCTAssertTrue(grid.waitForExistence(timeout: 10), "grid back")
        XCTAssertFalse(el("viewer-close").exists, "viewer closed by swipe down")
    }

    /// Prompt sheet shows readable sections, never raw JSON.
    func test07_PromptSheetReadable() {
        launch()
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-more"), "viewer menu")
        el("viewer-more").tap()
        let item = app.buttons["Prompt info"]
        need(item, "prompt info menu item")
        item.tap()
        need(app.staticTexts["Prompt"], "prompt sheet")
        let mix = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'artist:nyantcha'")).firstMatch
        need(mix, "artist mix text")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Artists:'")).firstMatch.exists)
        let json = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '\"sequence\"' OR label CONTAINS '\"text\"'"))
        XCTAssertEqual(json.count, 0, "no raw JSON in the prompt sheet")
        shot("07 prompt sheet")
    }

    /// V3 albums and tags are reachable; mixes are split into chunk names / V5 / 4.5 / V3.
    func test08_V3AndMixGroups() {
        launch()
        openSidebar()
        el("side-albums").tap()
        let v3 = app.buttons["V3"]
        need(v3, "version switch")
        v3.tap()
        let row = el("side-row-v3 solo")
        need(row, "v3 album row")
        shot("08 v3 albums")
        row.tap()
        need(grid.cells.firstMatch, "v3 grid")
        XCTAssertTrue(waitCount("120 / 120"), "v3 album total, got \(countLabel())")

        openSidebar()
        el("side-mixes").tap()
        need(el("side-row-U0UGJK"), "chunk-named mix")
        XCTAssertTrue(el("side-row-U0UGJK").label.contains("scia riz aroma nyan mix best"), "mix shows its chunk name: \(el("side-row-U0UGJK").label)")
        let v5chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'V5'")).firstMatch
        need(v5chip, "V5 chip")
        v5chip.tap()
        need(el("side-row-U04J5R"), "v5 mix")
        XCTAssertFalse(el("side-row-U0UGJK").exists, "chunk mix hidden under V5")
        shot("08 mix groups")
    }

    /// The search bar is always visible and typing in it works.
    func test09_SearchBarVisibleAndWorks() {
        launch()
        let field = app.searchFields.firstMatch
        need(field, "search field visible without pulling down")
        XCTAssertTrue(field.isHittable, "search field must be on screen")
        field.tap()
        field.typeText("mix:U0UGJK\n")
        need(grid.cells.firstMatch, "search results")
        XCTAssertTrue(waitCount("20 / 20"), "search total, got \(countLabel())")
        shot("09 search results")
    }
}
