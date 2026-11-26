import XCTest

/// #90: search facets blank in V5 / V3 (V5 used V3's label list, no series), the two Search top-bar
/// toggles (search as you type, hide chip rows), Select on a group header, the six-tab bar with Mixes,
/// Generate prefill / auto close / Count tab, and the pose drawer's full pose labels under a group.
final class Issue90UITests: XCTestCase {
    var app: XCUIApplication!
    private let server = "http://127.0.0.1:8899"

    override func setUp() {
        continueAfterFailure = true
        _ = try? Data(contentsOf: URL(string: server + "/_reset")!)
    }

    private func launch(_ sets: [String] = []) {
        app = XCUIApplication()
        var args = ["-uiTestReset", "-uiTestNoSync"]
        for s in ["server=" + server, "sendToPC=false", "viewerAutoHideSecs=0"] + sets {
            args += ["-uiTestSet", s]
        }
        app.launchArguments = args
        app.launch()
    }

    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func text(_ t: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", t)).firstMatch
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "90 " + name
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

    private func chip(_ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func searchTab() {
        need(app.buttons["tab-Search"], "Search tab")
        app.buttons["tab-Search"].tap()
        need(el("search-field"), "search field")
    }

    /// a menu item: the sidebar's hidden version picker has buttons with the same names, so the one on screen
    private func menuItem(_ label: String) -> XCUIElement {
        let q = app.buttons.matching(NSPredicate(format: "label == %@", label))
        for i in 0..<q.count where q.element(boundBy: i).isHittable { return q.element(boundBy: i) }
        return q.firstMatch
    }

    private func pickVersion(_ v: String) {
        let ver = chip("4.5 ▾")
        need(ver, "version chip")
        ver.tap()
        sleep(1)
        need(menuItem(v), "version " + v)
        menuItem(v).tap()
        need(chip(v + " ▾"), "version chip shows " + v)
    }

    /// The bug: in V5 the Male / Body / Series / Scene sheets opened empty.
    func test90a_V5FacetsFilled() {
        launch()
        searchTab()
        pickVersion("V5")
        for (c, row) in [("Male ▾", "shoota"), ("Body ▾", "body thick"), ("Scene ▾", "background beach"),
                         ("Series ▾", "One Piece")] {
            let b = chip(c)
            need(b, "chip " + c)
            b.tap()
            need(text(row), c + " lists " + row)
            shot("a " + c)
            el("facet-done").tap()
            sleep(1)
        }
    }

    /// V3 too: Series was always empty there.
    func test90b_V3SeriesFilled() {
        launch()
        searchTab()
        pickVersion("V3")
        chip("Series ▾").tap()
        need(text("Genshin Impact"), "V3 Series lists Genshin Impact")
        shot("b V3 series")
        el("facet-done").tap()
    }

    /// Top-bar toggles: hide chip rows, and search as you type shows results without Return.
    func test90c_Toggles() {
        launch()
        searchTab()
        need(el("search-chips-toggle"), "hide chips toggle")
        need(el("search-scope"), "chip rows shown")
        el("search-chips-toggle").tap()
        XCTAssertFalse(el("search-scope").waitForExistence(timeout: 2), "chip rows hidden")
        el("search-chips-toggle").tap()
        need(el("search-scope"), "chip rows back")
        el("search-live-toggle").tap()
        let field = el("search-field")
        field.tap()
        field.typeText("yae miko")
        need(el("search-live-term"), "live term shown while typing")
        need(grid.cells.firstMatch, "live results without Return")
        shot("c live typing")
        el("search-live-toggle").tap()          // back to the default for the other tests
    }

    /// Select on a group header selects that group's images.
    func test90d_GroupSelect() {
        launch()
        searchTab()
        let field = el("search-field")
        field.tap()
        field.typeText("yae")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "yae miko")).firstMatch
        need(row, "character suggestion")
        row.tap()
        need(grid.cells.firstMatch, "results")
        el("search-group").tap()
        app.buttons["Group by mix"].tap()
        let sel = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "group-select-")).firstMatch
        need(sel, "Select button on a group header")
        sel.tap()
        need(el("batch-count"), "selection bar")
        let label = el("batch-count").label
        XCTAssertFalse(label.hasPrefix("0 "), "group selected: " + label)
        shot("d group selected")
        el("search-group").tap()
        app.buttons["No groups"].tap()
    }

    /// The selection pill sits fully above the tab bar (it went under the bar after #90), and a
    /// grid cell at the bottom is not hidden under it either.
    func test90h_SelectionBarAboveTabBar() {
        launch()
        searchTab()
        let field = el("search-field")
        field.tap()
        field.typeText("yae")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "yae miko")).firstMatch
        need(row, "character suggestion")
        row.tap()
        need(grid.cells.firstMatch, "results")
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        need(el("batch-bar"), "selection bar")
        need(el("tabbar"), "tab bar")
        let bar = el("batch-bar").frame, tabs = el("tabbar").frame
        shot("h selection bar vs tab bar")
        XCTAssertLessThanOrEqual(bar.maxY, tabs.minY + 0.5, "selection bar bottom \(bar.maxY) is under the tab bar top \(tabs.minY)")
        XCTAssertLessThanOrEqual(grid.frame.maxY, tabs.minY + 0.5, "grid bottom \(grid.frame.maxY) runs under the tab bar top \(tabs.minY)")
        el("pill-exit").tap()
    }

    /// Six tabs fit in the bar; Mixes opens the mix cards.
    func test90e_SixTabs() {
        launch()
        for t in ["Albums", "Search", "Mixes", "Jobs", "Wiki", "Unlabeled"] {
            need(app.buttons["tab-" + t], "tab " + t)
            XCTAssertTrue(app.buttons["tab-" + t].isHittable, "tab hittable " + t)
        }
        app.buttons["tab-Mixes"].tap()
        need(el("mixcards-search"), "mix cards on the Mixes tab")
        shot("e mixes tab")
        app.buttons["tab-Jobs"].tap()
        need(app.navigationBars["Jobs"], "Jobs tab")
        app.buttons["tab-Mixes"].tap()
        need(el("mixcards-search"), "Mixes again")
    }

    /// Generate: Start closes the sheet; reopened, it starts from the last options; Count tab reads / saves.
    func test90f_GenerateSheet() {
        launch()
        searchTab()
        let field = el("search-field")
        field.tap()
        field.typeText("yae")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "yae miko")).firstMatch
        need(row, "character suggestion")
        row.tap()
        need(grid.cells.firstMatch, "results")
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        // the selection bar's gen pill: hold = the Generate menu
        need(el("pill-gen"), "gen in the selection bar")
        el("pill-gen").press(forDuration: 1.2)
        need(menuItem("Generate with options..."), "Generate menu")
        menuItem("Generate with options...").tap()
        need(el("gen-start"), "Generate sheet")
        el("gen-mode").tap()
        sleep(1)
        need(menuItem("i2i"), "mode menu")
        menuItem("i2i").tap()
        el("gen-start").tap()
        XCTAssertFalse(el("gen-start").waitForExistence(timeout: 3) && el("gen-start").isHittable, "sheet closed after Start")
        shot("f1 closed after start")
        // reopen: the last options are filled in (mode i2i shows the strength slider)
        el("pill-gen").press(forDuration: 1.2)
        need(menuItem("Again: i2i, 0.78"), "Again with the last settings in the gen hold menu")
        menuItem("Generate with options...").tap()
        need(el("gen-strength"), "prefilled with the last mode (i2i strength)")
        // Count tab
        el("gen-tabs").buttons["Count"].tap()
        need(el("count-repi2i"), "Count tab")
        // two steppers (txt2img, i2i chain): the second one's + button
        let plus = app.buttons.matching(NSPredicate(format: "label == %@", "Increment"))
        need(plus.element(boundBy: 1), "i2i chain + button")
        plus.element(boundBy: 1).tap()
        el("count-save").tap()
        need(el("count-status"), "count saved")
        XCTAssertTrue(el("count-status").label.contains("i2i chain x2"), el("count-status").label)
        shot("f2 count tab")
    }

    /// Pose drawer: a pose group row lists its full pose labels when opened.
    func test90g_DrawerCombos() {
        launch()
        let handle = el("sidebar-handle")
        if handle.waitForExistence(timeout: 20) { handle.tap() } else { el("toolbar-sidebar").tap() }
        need(el("side-tags"), "sidebar")
        el("side-tags").tap()
        need(el("side-poseopen-oral"), "oral row")
        XCTAssertFalse(el("side-combo-oral cowboy shot").exists, "combos hidden until opened")
        el("side-poseopen-oral").tap()
        need(el("side-combo-oral cowboy shot"), "full pose label under oral")
        shot("g drawer combos")
    }
}
