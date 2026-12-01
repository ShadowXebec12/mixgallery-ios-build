import XCTest

/// Round 107: character picker tabs, Filters Hide menu + Clear, Prompt sheet edit / randomizer / mix card
/// buttons, labels from the single viewer in a grouped chip view, pins. Mock server only.
final class Issue107UITests: XCTestCase {
    var app: XCUIApplication!
    private let server = "http://127.0.0.1:8899"

    override func setUp() {
        continueAfterFailure = true
        _ = try? Data(contentsOf: URL(string: server + "/_reset")!)
    }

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

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "107 " + name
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

    private var grid: XCUIElement { app.collectionViews["grid"].firstMatch }

    private func openAlbum(_ name: String = "frontal pinup") {
        let handle = el("sidebar-handle")
        if handle.waitForExistence(timeout: 20) { handle.tap() } else { el("toolbar-sidebar").tap() }
        need(el("side-albums"), "sidebar opened")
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

    private func find(_ e: XCUIElement, _ n: Int = 8) {
        var tries = 0
        while !(e.exists && e.isHittable && e.frame.maxY < app.frame.maxY - 60) && tries < n { app.swipeUp(); tries += 1 }
    }

    func test107a_FiltersHideMenuAndClear() {
        launch()
        openAlbum()
        el("toolbar-filters").tap()
        need(el("filter-apply"), "filters sheet")
        XCTAssertTrue(el("filter-clear").exists && el("filter-clear").frame.width > 60, "Clear is on screen: \(el("filter-clear").frame)")
        for id in ["filter-fav", "filter-untagged", "filter-hide-menu"] {
            XCTAssertLessThan(el(id).frame.height, 45, id + " stays on one line")
        }
        shot("a1 filters")
        el("filter-hide-menu").tap()
        need(app.buttons["After labeling"], "After labeling in the Hide menu")
        shot("a2 hide menu")
        let types = app.buttons["Which label types..."]
        need(types, "Which label types")
        types.tap()
        need(el("hidetype-Body"), "Body type switch")
        shot("a3 label types")
    }

    func test107b_PickerTabs() {
        launch()
        app.tabBars.buttons["Jobs"].exists ? app.tabBars.buttons["Jobs"].tap() : app.buttons["Jobs"].firstMatch.tap()
        find(el("jobs-addchars"), 25)
        need(el("jobs-addchars"), "queue characters link")
        el("jobs-addchars").tap()
        need(el("job-chars"), "pick characters button")
        el("job-chars").tap()
        need(el("charpick-fav-yae miko"), "favorites tab")
        shot("b1 favorites")
        el("charpick-tab-refs").tap()
        need(el("charpick-ref-yae miko"), "refs tab")
        shot("b2 refs")
        el("charpick-tab-genned").tap()
        need(el("charpick-genned-kugisaki nobara"), "genned tab")
        let f = app.searchFields.firstMatch
        need(f, "search field")
        f.tap()
        f.typeText("s:jjk")
        need(el("charpick-genned-kugisaki nobara"), "s:jjk finds the jujutsu kaisen name")
        shot("b3 s:jjk")
        f.buttons.firstMatch.tap()
        f.typeText("s:one piece")
        sleep(2)
        XCTAssertFalse(el("charpick-genned-kugisaki nobara").exists, "s:one piece hides it")
        f.buttons.firstMatch.tap()
        sleep(1)
        el("charpick-genned-kugisaki nobara").press(forDuration: 1.2)
        let use = app.buttons["Use v4.5 / V5: 1.6::kugisaki nobara, jujutsu kaisen::"]
        need(use, "v4.5 style in the hold menu")
        need(app.buttons["Use v3: {{{kugisaki nobara,jujutsu kaisen}}}"], "v3 style in the hold menu")
        shot("b4 hold menu")
        use.tap()
        need(el("charpick-tab-picked"), "picked tab")
        shot("b5 picked")
    }

    func test107c_PromptSheet() {
        launch()
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-promptinfo"), "prompt info")
        el("viewer-promptinfo").tap()
        need(el("prompt-random-all"), "All sections switch")
        need(el("prompt-mixcard"), "mix card button")
        shot("c1 prompt sheet")
        find(el("prompt-random-face"))
        need(el("prompt-random-face"), "face randomizer switch")
        find(el("prompt-edit"), 14)
        need(el("prompt-edit"), "Edit button")
        shot("c2 full prompt")
        el("prompt-edit").tap()
        need(el("prompt-edit-save"), "edit sheet")
        XCTAssertFalse(app.buttons["prompt-edit-save"].firstMatch.isEnabled, "Save is off until something changed")
        let box = app.textViews["prompt-edit-base"].firstMatch
        box.tap()
        box.typeText("zzz ")
        shot("c3 edit")
        el("prompt-edit-save").tap()
        sleep(3)
        XCTAssertEqual(posts("/prompt_edit").count, 1, "one save sent")
        find(el("prompt-edit-switch"), 14)
        need(el("prompt-edit-switch"), "Original / Edited switch after saving")
        shot("c4 edited")
    }

    /// The reported bug: a label set in the single viewer of a mix / prompt chip view (grouped by album).
    func test107d_ViewerLabelShowsInChipGrid() {
        launch(["chipScope_mix=true", "viewerLabelButtons=lower body"])
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-chip-mix"), "mix chip")
        el("viewer-chip-mix").tap()
        sleep(4)
        need(grid.cells.firstMatch, "chip grid")
        shot("d1 chip grid before")
        let cap = NSPredicate(format: "label CONTAINS %@", "lower body")
        let before = app.staticTexts.matching(cap).count
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-lb-lower body"), "lower body label button")
        el("viewer-lb-lower body").tap()
        sleep(2)
        XCTAssertEqual(posts("/label").count + posts("/label_batch").count, 1, "one label sent")
        if el("viewer-close").exists { el("viewer-close").tap() }
        sleep(2)
        shot("d2 chip grid after")
        XCTAssertGreaterThan(app.staticTexts.matching(cap).count, before, "the tile shows the label set in the viewer")
    }

    /// The ... menu must also open in a viewer opened from a chip grid.
    func test107f_MoreMenuInChipGrid() {
        launch(["chipScope_mix=true"])
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-chip-mix"), "mix chip")
        el("viewer-chip-mix").tap()
        sleep(6)
        shot("f1 chip grid")
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-more"), "viewer more")
        sleep(4)
        el("viewer-more").tap()
        need(app.buttons["Labels and quick tags"], "menu in the chip grid viewer", timeout: 6)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.9)).tap()
        sleep(1)
        shot("f2 after menu")
    }

    func test107e_Pin() {
        launch()
        openAlbum()
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 2).tap()
        need(el("pill-more"), "more")
        el("pill-more").tap()
        let pin = app.buttons["Pin to top"]
        need(pin, "Pin to top in More")
        shot("e1 more menu")
        pin.tap()
        sleep(3)
        let sent = posts("/grid_pins").compactMap { $0["json"] as? [String: Any] }
        XCTAssertEqual(sent.first?["view"] as? String, "album|v45|frontal pinup")
        XCTAssertEqual((sent.first?["items"] as? [[String: Any]])?.count, 1)
        need(el("tile-pin"), "pin badge on the tile")
        shot("e2 pinned")
    }
}
