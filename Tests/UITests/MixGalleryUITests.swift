import XCTest

/// Runs the real app in the simulator against Tests/mock_server.py (same response shapes as the live server).
final class MixGalleryUITests: XCTestCase {
    var app: XCUIApplication!
    private let server = "http://127.0.0.1:8899"

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: helpers

    /// Fresh settings every launch unless `keep` is true; extra settings are "key=value".
    private func launch(_ sets: [String] = [], keep: Bool = false, sync: Bool = false) {
        app = XCUIApplication()
        var args: [String] = keep ? [] : ["-uiTestReset"]
        if !sync { args.append("-uiTestNoSync") }
        // the viewer controls never fade out during tests unless a test asks for it
        for s in ["server=" + server, "slideshowSecs=1", "sendToPC=false", "viewerAutoHideSecs=0"] + sets {
            args += ["-uiTestSet", s]
        }
        app.launchArguments = args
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

    private func waitValue(_ e: XCUIElement, _ value: String, _ what: String, timeout: TimeInterval = 15,
                           file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if e.exists, (e.value as? String) == value { return }
            usleep(250_000)
        }
        shot("VALUE " + what)
        XCTFail("\(what): expected value \(value), got \(String(describing: e.value))", file: file, line: line)
    }

    private func waitLabel(_ e: XCUIElement, contains text: String, _ what: String, timeout: TimeInterval = 20,
                           file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if e.exists, e.label.contains(text) { return }
            usleep(250_000)
        }
        shot("LABEL " + what)
        XCTFail("\(what): expected label containing \(text), got \(e.exists ? e.label : "<missing>")", file: file, line: line)
    }

    private var grid: XCUIElement { app.collectionViews["grid"] }

    private func openSidebar() {
        let handle = el("sidebar-handle")
        if handle.waitForExistence(timeout: 20) { handle.tap() } else { el("toolbar-sidebar").tap() }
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

    private func waitCount(_ expected: String, timeout: TimeInterval = 20) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if el("grid-count").exists, el("grid-count").label == expected { return true }
            usleep(300_000)
        }
        return false
    }

    private func countNow() -> String { el("grid-count").exists ? el("grid-count").label : "<no count>" }

    private func tab(_ name: String) {
        let b = app.tabBars.buttons[name]
        need(b, "tab " + name)
        b.tap()
    }

    // MARK: tests

    /// An empty saved address (left by an old build) must reset to the real URL.
    func test01_ServerURLDefault() {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-uiTestNoSync", "-uiTestSet", "server="]
        app.launch()
        openSidebar()
        el("side-settings").tap()
        let field = el("settings-server")
        need(field, "server field")
        XCTAssertEqual(field.value as? String, "http://192.168.1.4:8899")
        shot("01 settings")
    }

    /// Bottom tabs exist; edge swipe opens the sidebar; tags are grouped; tap filters, X excludes.
    func test02_SidebarTagsIncludeAndExclude() {
        launch()
        for t in ["Albums", "Search", "Jobs", "Wiki", "Unlabeled"] { XCTAssertTrue(app.tabBars.buttons[t].waitForExistence(timeout: 15), "tab " + t) }
        need(el("sidebar-handle"), "sidebar handle")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        need(el("side-tags"), "sidebar opened by edge swipe")
        el("side-tags").tap()
        need(el("side-row-oral"), "tag row oral")
        XCTAssertTrue(app.staticTexts["Pose labels"].exists || app.staticTexts["POSE LABELS"].exists, "pose labels group")
        XCTAssertTrue(app.staticTexts["Meta labels"].exists || app.staticTexts["META LABELS"].exists, "meta labels group")
        XCTAssertTrue(el("side-x-oral").exists, "X button next to a tag")
        shot("02 sidebar tags")
        el("side-row-oral").tap()
        need(grid.cells.firstMatch, "grid after tag tap")
        XCTAssertTrue(waitCount("200 / 450"), "oral across 3 albums = 450, got \(countNow())")

        openSidebar()
        el("side-tags").tap()
        need(el("side-x-added to collection"), "X for a meta label")
        el("side-x-added to collection").tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()   // tap outside to close
        XCTAssertTrue(waitCount("200 / 225"), "oral minus added to collection = 225, got \(countNow())")
        need(el("chip-- added to collection"), "exclude chip")
        shot("02 excluded")
    }

    /// Paging, thumbnail shapes and the per-image buttons toggle from the top-right view options.
    func test03_PagingShapesAndTileButtons() {
        launch(["columns=8"])
        openAlbum()
        XCTAssertTrue(waitCount("200 / 450"), "first page, got \(countNow())")
        for _ in 0..<25 {
            if el("grid-count").label != "200 / 450" { break }
            grid.swipeUp(velocity: .fast)
        }
        XCTAssertNotEqual(el("grid-count").label, "200 / 450", "scrolling should load the next page")

        app.terminate()
        launch()
        openAlbum()
        let tall = grid.cells.firstMatch.frame
        XCTAssertEqual(Double(tall.height / tall.width), 1.5, accuracy: 0.08, "default tile is 2:3")
        XCTAssertFalse(el("tile-fav").exists, "clean grid by default")
        el("toolbar-view").tap()
        let sq = app.buttons["Square (crop)"]
        need(sq, "shape menu item")
        sq.tap()
        sleep(1)
        let square = grid.cells.firstMatch.frame
        XCTAssertEqual(Double(square.height / square.width), 1.0, accuracy: 0.08, "square tile")
        shot("03 square tiles")

        el("toolbar-view").tap()
        let tb = app.buttons["Buttons over images"]
        need(tb, "buttons over images toggle")
        tb.tap()
        let heart = el("tile-fav")
        need(heart, "per-image heart button")
        heart.tap()
        waitValue(el("tile-fav"), "on", "tile heart")
        shot("03 tile buttons")
    }

    /// Filter sheet: pose and meta labels are separate; tap includes, X excludes.
    func test04_FilterSheetIncludeExclude() {
        launch()
        openAlbum()
        XCTAssertTrue(waitCount("200 / 450"))
        el("toolbar-filters").tap()
        need(el("tag-oral"), "tag row in filter sheet")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'Pose labels'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'Meta labels'")).firstMatch.exists)
        shot("04 filter sheet")
        el("tag-oral").tap()
        el("filter-apply").tap()
        XCTAssertTrue(waitCount("150 / 150"), "include oral -> 150, got \(countNow())")

        el("toolbar-filters").tap()
        need(el("tagx-oral"), "X in filter sheet")
        el("tagx-oral").tap()
        el("filter-apply").tap()
        XCTAssertTrue(waitCount("200 / 300"), "exclude oral -> 300, got \(countNow())")

        el("toolbar-filters").tap()
        need(el("filter-clear"), "clear all")
        el("filter-clear").tap()
        el("filter-apply").tap()
        XCTAssertTrue(waitCount("200 / 450"), "cleared -> 450, got \(countNow())")
    }

    /// Multi-select and a batch rating that must reach the server (checked after a relaunch).
    func test05_SelectionAndBatchRate() {
        launch()
        openAlbum()
        el("toolbar-select").tap()
        need(el("batch-count"), "batch bar")
        grid.cells.element(boundBy: 0).tap()
        grid.cells.element(boundBy: 1).tap()
        grid.cells.element(boundBy: 2).tap()
        XCTAssertEqual(el("batch-count").label, "3 selected")
        el("batch-Rate").tap()
        let four = app.buttons["★★★★"]
        need(four, "rate menu item")
        four.tap()
        waitLabel(el("grid-toast"), contains: "3 done", "batch toast")
        shot("05 rated")

        app.terminate()
        launch(keep: true)
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-star-4"), "viewer stars")
        waitValue(el("viewer-star-4"), "on", "star 4 from the server")
        XCTAssertEqual(el("viewer-star-5").value as? String, "off")
    }

    /// Viewer: filmstrip, rating, favorite, slideshow, and a selection that survives closing the viewer.
    func test06_ViewerSelectionSlideshow() {
        launch()
        openAlbum("ass pinup")
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-close"), "viewer")
        need(app.collectionViews["viewer-filmstrip"], "filmstrip")
        XCTAssertTrue(app.staticTexts["ass000.png"].waitForExistence(timeout: 10), "filename shown")

        el("viewer-star-3").tap()
        waitValue(el("viewer-star-3"), "on", "star 3")
        el("viewer-fav").tap()
        waitValue(el("viewer-fav"), "on", "favorite")

        el("viewer-select").tap()
        waitValue(el("viewer-select"), "on", "select in viewer")
        app.collectionViews["viewer-filmstrip"].cells.element(boundBy: 2).tap()
        XCTAssertTrue(app.staticTexts["ass002.png"].waitForExistence(timeout: 10), "filmstrip jump")
        el("viewer-select").tap()
        waitLabel(el("viewer-selcount"), contains: "2 selected", "viewer selection count")
        shot("06 viewer selection")

        el("viewer-play").tap()
        let moved = NSPredicate { _, _ in !self.app.staticTexts["ass002.png"].exists }
        expectation(for: moved, evaluatedWith: nil)
        waitForExpectations(timeout: 12)
        el("viewer-play").tap()

        el("viewer-close").tap()
        need(el("batch-count"), "batch bar after closing the viewer")
        XCTAssertEqual(el("batch-count").label, "2 selected", "selection kept when the viewer closes")
        shot("06 selection kept")
    }

    /// Prompt sheet: readable sections (no raw JSON) and the quick copy row.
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
        need(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'artist:nyantcha'")).firstMatch, "artist mix text")
        XCTAssertTrue(app.buttons["Copy prompt"].exists, "quick copy row")
        let json = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '\"sequence\"' OR label CONTAINS '\"text\"'"))
        XCTAssertEqual(json.count, 0, "no raw JSON in the prompt sheet")
        shot("07 prompt sheet")
    }

    /// V3 albums; mixes split into chunk names / V5 / 4.5 / V3; mix card view.
    func test08_V3MixGroupsAndCards() {
        launch()
        openSidebar()
        el("side-albums").tap()
        let v3 = app.buttons["V3"]
        need(v3, "version switch")
        v3.tap()
        need(el("side-row-v3 solo"), "v3 album row")
        el("side-row-v3 solo").tap()
        need(grid.cells.firstMatch, "v3 grid")
        XCTAssertTrue(waitCount("120 / 120"), "v3 album total, got \(countNow())")

        openSidebar()
        el("side-mixes").tap()
        need(el("side-row-U0UGJK"), "chunk-named mix")
        XCTAssertTrue(el("side-row-U0UGJK").label.contains("scia riz aroma nyan mix best"), "mix shows its chunk name")
        let v5chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'V5'")).firstMatch
        need(v5chip, "V5 chip")
        v5chip.tap()
        need(el("side-row-U04J5R"), "v5 mix")
        XCTAssertFalse(el("side-row-U0UGJK").exists, "chunk mix hidden under V5")

        el("side-mixcards").tap()
        need(el("mixcards-count"), "mix cards screen")
        waitLabel(el("mixcards-count"), contains: "4 mixes", "mix card count")
        shot("08 mix cards")
        // the info button still opens the mix detail sheet
        el("mixinfo-U0UGJK").tap()
        need(el("mix-samples"), "mix detail")
        app.buttons["Close"].tap()
        // tapping the card itself goes straight to that mix's images
        el("mixcard-U0UGJK").tap()
        need(grid.cells.firstMatch, "mix images")
        XCTAssertTrue(waitCount("20 / 20"), "every image of the mix, got \(countNow())")
        need(el("mixpager-title"), "mix pager bar")
        let first = el("mixpager-title").label
        XCTAssertTrue(first.contains("scia riz aroma nyan mix best"), "pager shows the tapped mix, got \(first)")
        el("mixpager-next").tap()
        need(grid.cells.firstMatch, "next mix images")
        XCTAssertNotEqual(el("mixpager-title").label, first, "next arrow moved to another mix")
        shot("08 mix pager")
    }

    /// Search tab: one box searches every album (characters, filenames).
    func test09_GlobalSearch() {
        launch()
        tab("Search")
        let field = el("search-field")
        need(field, "search field")
        field.tap()
        field.typeText("yae")
        need(el("search-char-yae miko"), "character suggestion")
        shot("09 search suggestions")
        el("search-char-yae miko").tap()
        need(grid.cells.firstMatch, "global results")
        XCTAssertTrue(waitCount("200 / 450"), "yae miko across all albums = 450, got \(countNow())")

        app.navigationBars.buttons.firstMatch.tap()      // back to search
        need(field, "search field again")
        field.tap()
        field.typeText("\u{8}\u{8}\u{8}fro00")
        need(el("search-name"), "filename search row")
        el("search-name").tap()
        XCTAssertTrue(waitCount("10 / 10"), "filename contains fro00 = 10, got \(countNow())")
        shot("09 filename search")
    }

    /// Jobs tab: status, run a command, save it as a job, run the saved job.
    func test10_JobsRunAndSave() {
        launch()
        tab("Jobs")
        waitLabel(el("jobs-state"), contains: "Idle", "char gen status")
        el("jobs-raw").tap()
        need(el("job-run"), "run button")
        el("job-run").tap()
        waitLabel(el("job-result"), contains: "running", "status result")
        el("job-save").tap()
        let save = app.alerts.buttons["Save"]
        need(save, "save alert")
        save.tap()
        app.navigationBars.buttons.firstMatch.tap()
        need(el("saved-run-status"), "saved job row")
        shot("10 saved job")
        el("saved-run-status").tap()
        waitLabel(el("jobs-last-result"), contains: "status", "saved job result")
    }

    /// Wiki tab: album tags by section, pick several, copy as randomizer.
    func test11_WikiRandomizer() {
        launch()
        tab("Wiki")
        need(el("wiki-album-frontal pinup"), "wiki album list")
        el("wiki-album-frontal pinup").tap()
        need(el("wiki-tag-aged up"), "face tags")
        el("wiki-pick-aged up").tap()
        el("wiki-pick-thick lips").tap()
        waitLabel(el("wiki-picked-count"), contains: "2 picked", "picked count")
        XCTAssertTrue(app.staticTexts["||aged up|thick lips||"].waitForExistence(timeout: 5), "randomizer preview")
        el("wiki-copy-randomizer").tap()
        waitLabel(el("wiki-note"), contains: "Copied randomizer", "copy note")
        el("wiki-mode-body").tap()
        need(el("wiki-tag-huge ass"), "body tags")
        shot("11 wiki")
        // snippets: thumbnails beside the text, tapping them opens the sample images
        el("wiki-mode-snippets").tap()
        need(el("wiki-snippet-samples-huge ass|wide hips"), "snippet thumbnails")
        shot("11 wiki snippets")
        el("wiki-snippet-samples-huge ass|wide hips").tap()
        need(grid.cells.firstMatch, "snippet sample images")
        XCTAssertTrue(waitCount("6 / 6"), "six snippet samples, got \(countNow())")
    }

    /// Sort has its own top-right button, not a tab inside the filter sheet.
    func test14_SortButton() {
        launch()
        openAlbum()
        need(el("toolbar-sort"), "sort button")
        el("toolbar-sort").tap()
        let newest = app.buttons["Date, newest first"]
        need(newest, "sort menu")
        XCTAssertTrue(app.buttons["Character"].exists, "character sort")
        XCTAssertTrue(app.buttons["Template id"].exists, "template id sort")
        shot("14 sort menu")
        newest.tap()
        need(el("chip-sort: Date, newest first"), "sort chip")
        need(grid.cells.firstMatch, "sorted grid")
    }

    /// Queue characters: pick several from the lists (no typing), then run.
    func test15_JobsCharPicker() {
        launch()
        tab("Jobs")
        need(el("jobs-addchars"), "queue characters link")
        el("jobs-addchars").tap()
        need(el("job-chars"), "pick characters button")
        el("job-chars").tap()
        need(el("charpick-fav-yae miko"), "favorites list")
        el("charpick-fav-yae miko").tap()
        el("charpick-fav-doll (one piece)").tap()
        need(el("charpick-picked-yae miko"), "picked section")
        shot("15 char picker")
        el("charpick-done").tap()
        need(el("job-run"), "run button")
        el("job-run").tap()
        waitLabel(el("job-result"), contains: "doll (one piece)", "both picked characters sent")
        waitLabel(el("job-result"), contains: "yae miko", "both picked characters sent")
    }

    /// Bookmarks and settings are backed up on the laptop and come back after the app's data is wiped.
    func test13_LaptopBackupRestores() {
        launch(sync: true)
        openAlbum()
        el("toolbar-view").tap()
        let bm = app.buttons["Bookmark this view"]
        need(bm, "bookmark menu item")
        bm.tap()
        el("toolbar-view").tap()
        let sq = app.buttons["Square (crop)"]
        need(sq, "shape menu item")
        sq.tap()
        sleep(6)                                   // 2 s debounce, then the push
        app.terminate()

        launch(sync: true)                         // -uiTestReset wiped everything on the phone
        openSidebar()
        el("side-bookmarks").tap()
        need(el("bookmark-frontal pinup"), "bookmark restored from the laptop")
        shot("13 bookmark restored")
        el("bookmark-frontal pinup").tap()
        need(grid.cells.firstMatch, "bookmarked album opens")
        let tile = grid.cells.firstMatch.frame
        XCTAssertEqual(Double(tile.height / tile.width), 1.0, accuracy: 0.08, "thumbnail shape restored too")
    }

    /// Unlabeled tab: classifier groups; labeling an image removes it from the group.
    func test14_UnlabeledTabLabelRemoves() {
        launch()
        tab("Unlabeled")
        need(el("unlabeled-group-paizuri"), "classifier group")
        waitLabel(el("unlabeled-total"), contains: "12 unlabeled", "unlabeled total")
        shot("14 unlabeled groups")
        el("unlabeled-group-paizuri").tap()
        need(grid.cells.firstMatch, "unlabeled grid")
        XCTAssertTrue(waitCount("8 / 8"), "paizuri group, got \(countNow())")
        el("toolbar-select").tap()
        need(el("batch-count"), "batch bar")
        grid.cells.element(boundBy: 0).tap()
        el("batch-Label...").tap()
        need(el("pick-label-oral"), "label picker")
        el("pick-label-oral").tap()
        waitLabel(el("grid-toast"), contains: "removed from this view", "removal toast")
        el("batch-Done").tap()
        XCTAssertTrue(waitCount("7 / 7"), "labeled image left the group, got \(countNow())")
        shot("14 after labeling")
        app.navigationBars.buttons.firstMatch.tap()
        waitLabel(el("unlabeled-total"), contains: "11 unlabeled", "total after labeling")
    }

    /// Untagged-only filter in a normal album; labeling drops the image from the grid.
    func test15_UntaggedFilter() {
        launch()
        openAlbum("zz untagged test")
        XCTAssertTrue(waitCount("12 / 12"), "album total, got \(countNow())")
        el("toolbar-filters").tap()
        let toggle = el("filter-untagged")
        need(toggle, "untagged toggle")
        if toggle.switches.firstMatch.exists { toggle.switches.firstMatch.tap() } else { toggle.tap() }
        el("filter-apply").tap()
        XCTAssertTrue(waitCount("5 / 5"), "untagged only, got \(countNow())")
        need(el("chip-untagged only"), "untagged chip")
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        el("batch-Label...").tap()
        need(el("pick-label-oral"), "label picker")
        el("pick-label-oral").tap()
        waitLabel(el("grid-toast"), contains: "removed from this view", "removal toast")
        el("batch-Done").tap()
        XCTAssertTrue(waitCount("4 / 4"), "labeled image left the untagged view, got \(countNow())")
        shot("15 untagged filter")
    }

    /// Gestures are assignable: double tap set to Favorite.
    func test12_CustomGesture() {
        launch(["gesture_doubleTap=favorite"])
        openAlbum()
        grid.cells.element(boundBy: 1).tap()
        need(el("viewer-fav"), "viewer")
        XCTAssertEqual(el("viewer-fav").value as? String, "off")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).doubleTap()
        waitValue(el("viewer-fav"), "on", "double tap = favorite")
        shot("12 gesture favorite")
    }

    private func waitHittable(_ id: String, _ want: Bool, _ what: String, timeout: TimeInterval = 12,
                              file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let e = el(id)
            if (e.exists && e.isHittable) == want { return }
            usleep(100_000)
        }
        shot("HITTABLE " + what)
        XCTFail(what, file: file, line: line)
    }

    /// Viewer: edge taps step between images, quick tag and label buttons toggle, and a chip filters the grid.
    func test18_ViewerEdgeTapButtonsChips() {
        launch(["viewerLabelButtons=average", "viewerQuickTagKeys=bad,cref"])
        openAlbum("ass pinup")
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-close"), "viewer")
        XCTAssertTrue(app.staticTexts["ass000.png"].waitForExistence(timeout: 10), "first image")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.45)).tap()
        XCTAssertTrue(app.staticTexts["ass001.png"].waitForExistence(timeout: 10), "right edge = next image")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.45)).tap()
        XCTAssertTrue(app.staticTexts["ass000.png"].waitForExistence(timeout: 10), "left edge = previous image")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.45)).tap()
        // the "First image" note fades in about two seconds, too short to check reliably: the image must just stay
        XCTAssertTrue(app.staticTexts["ass000.png"].exists, "left edge on the first image stays there")

        need(el("viewer-qt-bad"), "quick tag buttons")
        need(el("viewer-qt-cref"), "second picked quick tag")
        XCTAssertFalse(el("viewer-qt-no_name").exists, "only the picked quick tags show")
        el("viewer-qt-bad").tap()
        waitValue(el("viewer-qt-bad"), "on", "quick tag bad on")
        el("viewer-qt-bad").tap()
        waitValue(el("viewer-qt-bad"), "off", "quick tag bad off again")
        need(el("viewer-lb-average"), "label button")
        el("viewer-lb-average").tap()
        waitValue(el("viewer-lb-average"), "on", "label button average")
        need(el("viewer-chip-label-average"), "the new label shows as a chip")
        shot("18 viewer buttons")

        need(el("viewer-chip-char"), "character chip")
        XCTAssertEqual(el("viewer-chip-char").label, "doll (one piece)")
        need(el("viewer-chip-mix"), "mix chip")
        el("viewer-chip-mix").tap()
        need(el("filter-chips"), "grid filtered after a chip tap")
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "mix U0UGJK")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "mix filter chip on the grid")
        XCTAssertFalse(el("viewer-close").exists, "viewer closed after the chip tap")
        shot("18 chip filter")
    }

    /// Viewer: the controls fade out after the set time and one tap in the middle brings them back.
    func test19_ViewerAutoHide() {
        launch(["viewerAutoHideSecs=2"])
        openAlbum("ass pinup")
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-close"), "viewer")
        waitHittable("viewer-close", false, "controls fade out by themselves")
        waitHittable("viewer-star-3", false, "stars fade out too")
        let film = app.collectionViews["viewer-filmstrip"]
        XCTAssertFalse(film.exists && film.isHittable, "filmstrip fades out too")
        shot("19 controls hidden")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        waitHittable("viewer-close", true, "a tap in the middle brings the controls back", timeout: 6)
        el("viewer-close").tap()
        need(grid, "back on the grid")
    }

    /// Viewer: with the settings on, a rating, a favorite and a quick tag each step to the next image.
    func test20_ViewerAdvanceAfterTagging() {
        launch(["viewerAdvanceRate=true", "viewerAdvanceFav=true", "viewerAdvanceLabel=true", "viewerQuickTagKeys=bad"])
        openAlbum("ass pinup")
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-close"), "viewer")
        XCTAssertTrue(app.staticTexts["ass000.png"].waitForExistence(timeout: 10), "first image")

        el("viewer-star-4").tap()
        XCTAssertTrue(app.staticTexts["ass001.png"].waitForExistence(timeout: 10), "a rating steps to the next image")
        el("viewer-fav").tap()
        XCTAssertTrue(app.staticTexts["ass002.png"].waitForExistence(timeout: 10), "a favorite steps to the next image")
        need(el("viewer-qt-bad"), "quick tag button")
        el("viewer-qt-bad").tap()
        XCTAssertTrue(app.staticTexts["ass003.png"].waitForExistence(timeout: 10), "a quick tag steps to the next image")

        // what was added stayed on the images that were left behind
        app.collectionViews["viewer-filmstrip"].cells.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["ass000.png"].waitForExistence(timeout: 10), "back on the first image")
        waitValue(el("viewer-star-4"), "on", "rating kept on the first image")
        shot("20 advance after tagging")
    }
    /// v0.6: the sort button moved to the left of the title and still applies a sort.
    func test21_SortButtonIsOnTheLeft() {
        launch()
        openAlbum("ass pinup")
        let sort = el("toolbar-sort")
        need(sort, "sort button")
        // left half of the bar: it sits beside the back button, not with the trailing group
        let filters = el("toolbar-filters")
        need(filters, "filter button")
        XCTAssertLessThan(sort.frame.minX, filters.frame.minX,
                          "sort must sit to the left of the filter button")
        sort.tap()
        need(el("sort-name"), "sort menu")
        el("sort-name").tap()
        need(grid, "grid still there after sorting")
        shot("21 sort on the left")
    }

    /// v0.6: the version is visible in Settings, so the installed build can be identified.
    func test22_SettingsShowsVersion() {
        launch()
        el("toolbar-sidebar").tap()
        need(el("side-settings"), "settings button")
        el("side-settings").tap()
        need(app.navigationBars["Settings"], "settings sheet")
        let v = el("settings-version")
        var tries = 0
        while !v.exists && tries < 8 { app.swipeUp(); tries += 1 }
        need(v, "version row")
        XCTAssertTrue((v.label + v.value.debugDescription).contains("0."), "version looks like a number")
        shot("22 settings version")
    }

    /// v0.6: switching a button off in an order list hides it from the selection bar.
    func test23_OrderListHidesAnItem() {
        launch(["hidden_batchActions=fav"])
        openAlbum("ass pinup")
        el("toolbar-select").tap()
        need(el("batch-count"), "selection bar")
        XCTAssertFalse(el("batch-Fav").exists, "a hidden selection-bar button must not be drawn")
        XCTAssertTrue(el("batch-Copy").exists, "the others are still there")
        shot("23 hidden batch button")
    }

    /// v0.6: the copy chips over a tile appear once they are switched on.
    func test24_TileCopyChips() {
        launch(["tileButtons=true", "hidden_tileButtons="])
        openAlbum("ass pinup")
        need(grid, "grid")
        need(el("tile-copy-prompt"), "the P copy chip over the first tile")
        shot("24 tile copy chips")
    }

    /// v0.6: the filter sheet offers AND / OR once two labels are picked.
    func test25_LabelMatchModeToggle() {
        launch()
        openAlbum("ass pinup")
        el("toolbar-filters").tap()
        need(el("filter-label-mode"), "the match mode control")
        shot("25 and or toggle")
    }

    /// Issue #6: scrolling showed the same set of images over and over. A fast scroll asked for
    /// the same page several times and every copy was added to the grid. Each page must be
    /// requested exactly once.
    func test26_ScrollNeverFetchesAPageTwice() {
        func hits() -> [String: Int] {
            let data = try! Data(contentsOf: URL(string: server + "/_pagehits")!)
            let all = (try! JSONSerialization.jsonObject(with: data)) as! [String: Int]
            return all.filter { $0.key.hasPrefix("/pose|ass pinup|") }
        }
        let before = hits()     // earlier tests share the mock server; count only this test's requests
        launch()
        openAlbum("ass pinup")
        var mine: [String: Int] = [:]
        for _ in 0..<40 {
            grid.swipeUp(velocity: .fast)
            mine = hits().reduce(into: [:]) { $0[$1.key] = $1.value - (before[$1.key] ?? 0) }
            if (mine["/pose|ass pinup|2|"] ?? 0) > 0 { break }
        }
        sleep(2)
        mine = hits().reduce(into: [:]) { $0[$1.key] = $1.value - (before[$1.key] ?? 0) }
        shot("26 after fast scrolling")
        print("PAGEHITS", mine)
        XCTAssertGreaterThan(mine["/pose|ass pinup|2|"] ?? 0, 0, "scrolled to the last page: \(mine)")
        for (k, n) in mine where k != "/pose|ass pinup|0|" {
            XCTAssertEqual(n, 1, "page requested \(n) times: \(k)")
        }
    /// Issue #16: labels picked under Settings > Always excluded labels are left out of every grid,
    /// on top of whatever the filter sheet excludes.
    func test26_AlwaysExcludedLabels() {
        launch(["permaExcludeLabels=oral"])
        openAlbum("frontal pinup")
        sleep(2)
        let data = try! Data(contentsOf: URL(string: server + "/_lastpose")!)
        let q = (try! JSONSerialization.jsonObject(with: data)) as! [String: [String]]
        XCTAssertEqual(q["exclude"] ?? [], ["oral"], "album request carries the always-excluded label: \(q)")
        shot("26 always excluded")
        // the Settings row shows the count
        openSidebar()
        need(el("side-settings"), "settings button")
        el("side-settings").tap()
        let row = el("settings-permaexclude")
        need(row, "always excluded row")
        XCTAssertTrue(row.label.contains("(1)"), "row shows 1 label: \(row.label)")
    /// Issue #4: a swipe up that drifts sideways must stay a swipe up. In the viewer it must not
    /// change the image; in the grid it must not open the sidebar.
    func test26_DiagonalSwipeUpStaysVertical() {
        launch(["gesture_swipeUp=none"])
        openAlbum("ass pinup")
        let g = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.75))
        g.press(forDuration: 0.05, thenDragTo: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.35)))
        sleep(1)
        let side = el("side-albums")
        XCTAssertFalse(side.exists && side.frame.maxX > 0 && !side.frame.isEmpty,
                       "diagonal swipe up in the grid opened the sidebar")
        shot("26 grid after diagonal swipe")

        grid.cells.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["ass000.png"].waitForExistence(timeout: 10), "viewer on the first image")
        let win = app.windows.firstMatch
        for dx in [0.25, -0.25] {
            win.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: win.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + dx, dy: 0.3)))
            sleep(1)
            XCTAssertTrue(app.staticTexts["ass000.png"].exists, "diagonal swipe up changed the image (dx \(dx))")
        }
        shot("26 viewer after diagonal swipes")
    /// Issue #14: after a gen from the Generate sheet, the viewer menu has "Again: ..." which sends
    /// the same options for the image on screen, and the sheet offers "Use last settings".
    func test26_GenerateAgainWithLastSettings() {
        launch()
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-more"), "viewer menu")
        el("viewer-more").tap()
        need(app.buttons["Generate with options..."], "generate with options item")
        app.buttons["Generate with options..."].tap()
        need(el("gen-start"), "generate sheet")
        XCTAssertFalse(el("gen-use-last").exists, "no last settings before the first gen")
        el("gen-start").tap()
        sleep(2)
        el("viewer-more").tap()
        let again = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Again: Regen'")).firstMatch
        need(again, "Again item in the viewer menu")
        again.tap()
        sleep(2)
        let data = try! Data(contentsOf: URL(string: server + "/_log")!)
        let log = (try! JSONSerialization.jsonObject(with: data)) as! [[String: Any]]
        let regens = log.filter { ($0["path"] as? String) == "/regen" }
        XCTAssertEqual(regens.count, 2, "sheet gen + again gen: \(regens)")
        el("viewer-more").tap()
        app.buttons["Generate with options..."].tap()
        need(el("gen-use-last"), "Use last settings button")
        shot("26 use last settings")
    }
}
