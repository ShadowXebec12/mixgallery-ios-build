import XCTest

/// #109: the Generate page's Refs tab crashed the app with the live ref list (335 refs, Show all,
/// two refs whose files are gone). The mock now serves that list.
final class Issue109UITests: XCTestCase {
    var app: XCUIApplication!
    private let server = "http://127.0.0.1:8899"

    override func setUp() {
        continueAfterFailure = true
        _ = try? Data(contentsOf: URL(string: server + "/_reset")!)
    }

    private func launch() {
        app = XCUIApplication()
        var args = ["-uiTestReset", "-uiTestNoSync"]
        for s in ["server=" + server, "sendToPC=false", "viewerAutoHideSecs=0"] {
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
        a.name = "109 " + name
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

    private func alive(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, "app died at: " + step, file: file, line: line)
    }

    /// Open Generate, go to Refs, Show all, scroll to the end, hold a far ref, filter.
    func test109a_RefsShowAll() {
        launch()
        need(app.buttons["tab-Search"], "Search tab")
        app.buttons["tab-Search"].tap()
        let field = el("search-field")
        need(field, "search field")
        field.tap()
        field.typeText("yae")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "yae miko")).firstMatch
        need(row, "character suggestion")
        row.tap()
        let grid = app.collectionViews["grid"]
        need(grid.cells.firstMatch, "results")
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        need(el("pill-gen"), "gen in the selection bar")
        el("pill-gen").press(forDuration: 1.2)
        let opts = app.buttons["Generate with options..."]
        need(opts, "Generate with options")
        opts.tap()
        need(el("gen-tabs"), "Generate tabs")
        el("gen-tabs").buttons["Refs"].tap()
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "genref-"))
        need(tiles.firstMatch, "ref tiles on the Refs tab")
        sleep(2)
        alive("open Refs tab")
        shot("a refs tab")

        var n = 0
        let showAll = app.buttons["Show all 335"]
        while !showAll.isHittable && n < 10 { app.swipeUp(); n += 1 }
        need(showAll, "Show all 335", timeout: 3)
        showAll.tap()
        sleep(2)
        alive("Show all")
        shot("b show all")
        for i in 0..<25 {
            app.swipeUp()
            if i % 5 == 4 { alive("scroll \(i + 1)") }
        }
        sleep(2)
        alive("scrolled to the end")
        shot("c end")

        // hold a ref far down the list (preview + menu), then dismiss
        let far = tiles.allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(far, "a visible tile after scrolling")
        far?.press(forDuration: 1.2)
        need(app.buttons["Copy to PC clip"], "hold menu on a far ref", timeout: 5)
        shot("d hold")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        sleep(1)
        alive("hold + dismiss")

        // back up, tap the dead refs (48/49), filter
        for _ in 0..<25 { app.swipeDown() }
        alive("scroll back")
        let filter = app.textFields["Filter by character"]
        if need(filter, "filter field", timeout: 5) {
            filter.tap()
            filter.typeText("tsukumo")
            sleep(2)
            alive("filter")
            shot("e filter")
        }
        alive("end")
    }
}
