import XCTest

/// #89 / #88: search broke on IPA 29c3700 ("The data couldn't be read because it isn't in the correct
/// format"): /search sends its groups as lists, the app's decoder choked on them. Also the new Scope and
/// Group chips, and a viewer chip tap from View selected (the #88 screenshot). The mock server sends the
/// live /search shapes now (groups = [name, count, start], every 7th image "not in pose dir").
final class Issue89UITests: XCTestCase {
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

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "89 " + name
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

    /// The decode error text from the issue screenshots must never show.
    private func noDecodeError(_ where_: String, file: StaticString = #filePath, line: UInt = #line) {
        let bad = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "correct format")).firstMatch
        if bad.exists { shot("DECODE ERROR " + where_) }
        XCTAssertFalse(bad.exists, "decode error shown: " + where_, file: file, line: line)
    }

    private func searchQueries() -> [[String: [String]]] {
        guard let d = try? Data(contentsOf: URL(string: server + "/_searchq")!),
              let a = try? JSONSerialization.jsonObject(with: d) as? [[String: [String]]] else { return [] }
        return a
    }

    private func searchFor(_ text: String, char: String) {
        app.buttons["tab-" + "Search"].tap()
        let field = el("search-field")
        need(field, "search field")
        field.tap()
        field.typeText(text)
        // suggestion rows have no id: the character row is the one whose text is the name
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", char)).firstMatch
        need(row, "character suggestion " + char)
        row.tap()
    }

    /// The bug itself: a character search shows images, not the decode error.
    func test89a_SearchShowsResults() {
        launch()
        searchFor("yae", char: "yae miko")
        need(grid.cells.firstMatch, "search results")
        sleep(1)
        noDecodeError("character search")
        shot("a search results")
    }

    /// Scope chip: Not in pose dirs sends scope=nopose and still shows images.
    func test89b_ScopeChip() {
        launch()
        searchFor("yae", char: "yae miko")
        need(grid.cells.firstMatch, "search results")
        el("search-scope").tap()
        let item = app.buttons["Not in pose dirs"]
        need(item, "scope menu")
        item.tap()
        need(grid.cells.firstMatch, "not-in-pose-dir results")
        sleep(1)
        noDecodeError("scope nopose")
        XCTAssertTrue(searchQueries().contains { ($0["scope"] ?? []) == ["nopose"] }, "scope=nopose sent")
        shot("b scope nopose")
        el("search-scope").tap()
        app.buttons["All images"].tap()          // leave the stored choice at the default for other tests
    }

    /// Group chip: Group by mix shows collapsible headers from the server's group list.
    func test89c_GroupByMix() {
        launch()
        searchFor("yae", char: "yae miko")
        need(grid.cells.firstMatch, "search results")
        el("search-group").tap()
        let item = app.buttons["Group by mix"]
        need(item, "group menu")
        item.tap()
        let header = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "group-header-U")).firstMatch
        need(header, "a mix group header")
        noDecodeError("group by mix")
        XCTAssertTrue(searchQueries().contains { ($0["group"] ?? []) == ["mix"] }, "group=mix sent")
        shot("c grouped by mix")
        el("search-group").tap()
        app.buttons["No groups"].tap()
    }

    /// #88 screenshot: a character chip tapped in the viewer opened from View selected.
    func test89d_ChipFromViewSelected() {
        launch(["columns=3"])
        let handle = el("sidebar-handle")
        if handle.waitForExistence(timeout: 20) { handle.tap() } else { el("toolbar-sidebar").tap() }
        need(el("side-albums"), "sidebar opened")
        el("side-albums").tap()
        need(el("side-row-ass pinup"), "album row")
        el("side-row-ass pinup").tap()
        need(grid.cells.firstMatch, "album grid")
        el("toolbar-select").tap()
        for k in [0, 1] { grid.cells.element(boundBy: k).tap() }
        grid.cells.element(boundBy: 1).press(forDuration: 1.2)
        let view = app.buttons["View selected (2)"]
        need(view, "View selected")
        view.tap()
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "viewer-chip-char-")).firstMatch
        need(chip, "character chip in the viewer")
        chip.tap()
        sleep(2)
        noDecodeError("chip from View selected")
        need(app.collectionViews["grid"].cells.firstMatch, "results after the chip tap")
        shot("d chip from view selected")
    }
}
