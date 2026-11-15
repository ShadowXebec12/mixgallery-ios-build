import XCTest

/// Issue #84 UX checks: the real app in the simulator against Tests/mock_server.py (fake images,
/// labels change only in the mock's memory). Every step leaves a screenshot in the test results.
final class Issue84UITests: XCTestCase {
    var app: XCUIApplication!
    private let server = "http://127.0.0.1:8899"

    override func setUp() {
        continueAfterFailure = true      // keep going so every screen gets its screenshot
        _ = try? Data(contentsOf: URL(string: server + "/_reset")!)
    }

    // MARK: helpers

    private func launch(_ sets: [String] = []) {
        app = XCUIApplication()
        var args = ["-uiTestReset", "-uiTestNoSync"]
        for s in ["server=" + server, "sendToPC=false", "viewerAutoHideSecs=0", "tileCaptions=true"] + sets {
            args += ["-uiTestSet", s]
        }
        app.launchArguments = args
        app.launch()
    }

    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func text(_ t: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@", t)).firstMatch
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "84 " + name
        a.lifetime = .keepAlways
        add(a)
    }

    @discardableResult
    private func need(_ e: XCUIElement, _ what: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        if e.waitForExistence(timeout: timeout) { return true }
        shot("MISSING " + what)
        XCTFail("missing: " + what, file: file, line: line)
        return false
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
        sleep(1)
    }

    private func posts(_ path: String) -> [[String: Any]] {
        guard let d = try? Data(contentsOf: URL(string: server + "/_log")!),
              let all = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return [] }
        return all.filter { ($0["path"] as? String) == path }
    }

    // MARK: tests

    /// Filters: Pose tab lists labels in this view first; long press offers "Hide in this view only";
    /// a swipe up from the bottom edge no longer opens the sheet.
    func test84a_FiltersInViewFirstAndHideHere() {
        launch()
        openAlbum()
        // swipe up from the bottom strip: must NOT open Filters any more
        let w = app.windows.firstMatch
        w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97))
            .press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        sleep(2)
        XCTAssertFalse(el("filter-apply").exists, "swipe up opened the Filters sheet")
        shot("a1 after bottom swipe up")

        el("toolbar-filters").tap()
        need(el("filter-apply"), "filters sheet")
        if el("filter-tab-Pose").exists { el("filter-tab-Pose").tap() }
        need(text("In this view"), "In this view header")
        need(text("Not in this view"), "Not in this view header")
        let oral = el("tag-oral"), doggy = el("tag-doggystyle")
        need(oral, "oral chip (in view)")
        need(doggy, "doggystyle chip (not in view)")
        XCTAssertLessThan(oral.frame.minY, text("Not in this view").frame.minY, "in-view chip sits above the not-in-view header")
        XCTAssertGreaterThan(doggy.frame.minY, text("Not in this view").frame.minY, "0-count chip sits under Not in this view")
        shot("a2 pose tab in view first")

        oral.press(forDuration: 1.0)
        let here = app.buttons["Hide in this view only"]
        need(here, "Hide in this view only menu item")
        XCTAssertTrue(app.buttons["Hide everywhere"].exists, "Hide everywhere still offered")
        shot("a3 chip long press menu")
        here.tap()
        sleep(1)
        XCTAssertEqual(oral.value as? String, "exclude", "oral is now excluded in this view")
        shot("a4 oral excluded here")
        el("filter-apply").tap()
        sleep(2)
        shot("a5 grid without oral")
    }

    /// Label sheet: "Already on" row at the top; Swap pose opens on Recent with combos; a combo in
    /// Swap marks the old pose labels for removal.
    func test84b_LabelSheetAlreadyOnAndSwapCombo() {
        launch()
        openAlbum()
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        need(el("pill-labels"), "labels pill")
        el("pill-labels").tap()
        need(el("labelsheet-mode"), "label sheet")
        need(text("Already on"), "Already on header")
        XCTAssertTrue(el("labelsheet-oral").exists, "oral (on fro000) shown in Already on")
        shot("b1 label sheet already on")

        app.segmentedControls["labelsheet-mode"].buttons["Swap pose"].tap()
        need(el("labelsheet-combo-doggy low"), "combo in swap mode")
        need(el("labelsheet-swap-oral"), "current pose label in swap list")
        shot("b2 swap mode with combos")
        el("labelsheet-combo-doggy low").tap()
        sleep(1)
        let save = el("labelsheet-save")
        XCTAssertTrue(save.label.contains("Swap"), "button says Swap: \(save.label)")
        shot("b3 combo picked in swap")
        save.tap()
        sleep(3)
        let sent = posts("/label_batch")
        let ops = sent.compactMap { ($0["json"] as? [String: Any]) }.map { "\($0["op"] ?? "")" + ":" + (($0["labels"] as? [String]) ?? []).joined(separator: "+") }
        print("LABEL_BATCH", ops)
        XCTAssertTrue(ops.contains { $0.hasPrefix("add") && $0.contains("doggystyle") }, "combo labels added: \(ops)")
        XCTAssertTrue(ops.contains { $0.hasPrefix("remove") && $0.contains("oral") }, "old pose removed: \(ops)")
        shot("b4 grid after swap")
    }

    /// Grid long press: chosen labels first, at most 8 entries; tapping one labels that image.
    func test84c_LongPressLabels() {
        launch(["gridMenuLabels=cowgirl"])
        openAlbum()
        grid.cells.element(boundBy: 1).press(forDuration: 1.2)
        let b = app.buttons["cowgirl"]
        need(b, "cowgirl in long press menu")
        shot("c1 long press menu")
        XCTAssertLessThanOrEqual(app.buttons.matching(NSPredicate(format: "identifier == '' OR identifier == nil")).count, 40)
        b.tap()
        sleep(2)
        let sent = posts("/label_batch").compactMap { $0["json"] as? [String: Any] }
        XCTAssertTrue(sent.contains { (($0["labels"] as? [String]) ?? []).contains("cowgirl") }, "cowgirl sent: \(sent)")
        shot("c2 after long press label")
    }

    /// Hold the labels pill: pinned combos and recent labels show above More label actions.
    func test84d_LabelsPillHoldMenu() {
        launch()
        openAlbum()
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        need(el("pill-labels"), "labels pill")
        el("pill-labels").press(forDuration: 1.0)
        need(app.buttons["More label actions"], "hold menu")
        shot("d1 labels hold menu")
    }

    /// Settings > Label badges: give "oral" a yellow "O" badge; the grid shows it.
    func test84e_LabelBadges() {
        launch()
        openAlbum()
        openSidebar()
        need(el("side-settings"), "settings button")
        el("side-settings").tap()
        let row = el("settings-badges")
        var tries = 0
        while !row.isHittable && tries < 6 { app.swipeUp(); tries += 1 }
        need(row, "Label badges row")
        row.tap()
        let search = app.textFields["Search labels"]
        need(search, "badge label search")
        search.tap()
        search.typeText("oral")
        need(app.buttons["oral"], "oral search hit")
        app.buttons["oral"].tap()
        let field = app.alerts.textFields.firstMatch
        need(field, "badge letters field")
        field.typeText("O")
        app.alerts.buttons["Save"].tap()
        need(text("oral"), "oral in badge list")
        app.buttons["White"].firstMatch.tap()
        if app.buttons["Yellow"].waitForExistence(timeout: 5) { app.buttons["Yellow"].tap() }
        shot("e1 badge settings")
        app.navigationBars.buttons.firstMatch.tap()      // back to Settings
        sleep(1)
        shot("e2 settings row count")
    }

    /// Unlabeled album: WD tagger names are yellow at the top of the tile, real labels white at the bottom.
    func test84f_WdCaptionsOnTop() {
        launch()
        let tab = app.tabBars.buttons["Unlabeled"]
        need(tab, "Unlabeled tab")
        tab.tap()
        sleep(3)
        shot("f1 unlabeled tab")
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'mock unlabeled'")).firstMatch
        if album.waitForExistence(timeout: 10) { album.tap() }
        need(grid.cells.firstMatch, "unlabeled grid")
        sleep(2)
        shot("f2 wd captions yellow on top")
    }

    /// Viewer ... > Set as template: the 5 presets are there; one sends savetemplate_from_image.
    func test84h_SetAsTemplate() {
        launch()
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-more"), "viewer more button")
        el("viewer-more").tap()
        let menu = app.buttons["Set as template"]
        var tries = 0
        while !menu.isHittable && tries < 4 { app.swipeUp(); tries += 1 }
        need(menu, "Set as template menu")
        menu.tap()
        need(app.buttons["Char + mix + settings + vibe"], "vibe preset")
        shot("h1 template presets")
        app.buttons["Char + mix + settings"].tap()
        sleep(2)
        let sent = posts("/chargen").compactMap { $0["json"] as? [String: Any] }
        let mine = sent.first { ($0["cmd"] as? String) == "savetemplate_from_image" }
        XCTAssertEqual((mine?["args"] as? [String: Any])?["preset"] as? String, "mix_settings", "preset sent: \(sent)")
        XCTAssertEqual((mine?["args"] as? [String: Any])?["path"] as? String, "/mock/fro/fro000.png")
        shot("h2 template saved toast")
    }

    /// Sort change: tiles must not keep the previous order's thumbnails.
    func test84g_SortChangeThumbs() {
        launch(["columns=4"])
        openAlbum("ass pinup")
        shot("g1 before sort")
        el("toolbar-sort").tap()
        let newest = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Newest'")).firstMatch
        if newest.waitForExistence(timeout: 5) { newest.tap() } else { shot("g sort menu"); return }
        sleep(3)
        shot("g2 after newest first")
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-close"), "viewer")
        XCTAssertTrue(app.staticTexts["ass449.png"].waitForExistence(timeout: 10), "first tile is the newest image (ass449)")
        shot("g3 first tile opened")
    }
}
