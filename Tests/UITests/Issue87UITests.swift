import XCTest

/// 2026-11-19 round: drag select from one image, label sheet hold-Save combo + Undo, combos in search,
/// Jobs tab lists, viewer Labels and quick tags grouping. Real app in the simulator against
/// Tests/mock_server.py; every step leaves a screenshot.
final class Issue87UITests: XCTestCase {
    var app: XCUIApplication!
    private let server = "http://127.0.0.1:8899"

    override func setUp() {
        continueAfterFailure = true
        _ = try? Data(contentsOf: URL(string: server + "/_reset")!)
    }

    private func launch(_ sets: [String] = [], reset: Bool = true) {
        app = XCUIApplication()
        var args = reset ? ["-uiTestReset", "-uiTestNoSync"] : ["-uiTestNoSync"]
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
        app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", t)).firstMatch
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "87 " + name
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

    private func selectedCount() -> Int {
        let l = el("batch-count").label
        return Int(l.split(separator: " ").first ?? "") ?? -1
    }

    /// Not in select mode: a sideways drag that starts on one image turns selection on and selects the run.
    func test87a_DragSelectFromOneImage() {
        launch(["columns=3"])
        openAlbum()
        XCTAssertFalse(el("batch-count").exists, "not selecting yet")
        let a = grid.cells.element(boundBy: 0), b = grid.cells.element(boundBy: 2)
        a.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: b.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        need(el("batch-count"), "selection bar after drag")
        sleep(1)
        let n = selectedCount()
        print("DRAGSELECT", el("batch-count").label)
        XCTAssertGreaterThanOrEqual(n, 2, "drag from one image selected the run: \(el("batch-count").label)")
        shot("a1 drag selected from one image")
    }

    private func openSheetOnTwo() {
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        grid.cells.element(boundBy: 1).tap()
        need(el("pill-labels"), "labels pill")
        el("pill-labels").tap()
        need(el("labelsheet-mode"), "label sheet")
    }

    /// Hold Save -> Save as combo, then apply: the combo lands in its pose folder and the labels go out.
    /// Then the sheet's Undo puts the two hidden images back, selected.
    func test87b_HoldSaveComboThenUndo() {
        launch(["hideAfterLabel=true", "columns=3"])
        openAlbum()
        openSheetOnTwo()
        el("labelsheet-tab-Pose").tap()
        need(el("labelsheet-cowgirl"), "cowgirl chip")
        el("labelsheet-cowgirl").tap()
        el("labelsheet-tab-Framing").tap()
        need(el("labelsheet-lower body"), "lower body chip")
        el("labelsheet-lower body").tap()
        shot("b1 two labels staged")
        el("labelsheet-save").press(forDuration: 1.2)
        let item = app.buttons["Save as combo, then apply"]
        need(item, "hold Save menu item")
        shot("b2 hold save menu")
        item.tap()
        need(app.alerts.firstMatch, "combo name alert")
        app.alerts.buttons["Save and apply"].tap()
        sleep(4)
        let batches = posts("/label_batch").compactMap { $0["json"] as? [String: Any] }
        let adds = batches.filter { ($0["op"] as? String) == "add" }.flatMap { ($0["labels"] as? [String]) ?? [] }
        XCTAssertTrue(adds.contains("cowgirl") && adds.contains("lower body"), "labels applied: \(batches)")
        let combos = posts("/label_combos").compactMap { $0["json"] as? [String: Any] }.last
        let list = (combos?["combos"] as? [[String: Any]]) ?? []
        let mine = list.first { (($0["labels"] as? [String]) ?? []).sorted() == ["cowgirl", "lower body"] }
        XCTAssertEqual(mine?["group"] as? String, "cowgirl", "combo filed under its pose folder: \(list)")
        XCTAssertTrue(((combos?["groups"] as? [String]) ?? []).contains("cowgirl"), "cowgirl folder made")
        shot("b3 grid after apply (2 hidden)")

        // #87 round 2: no Undo row in the label sheet any more; Undo lives in the View menu
        if !el("pill-labels").exists { el("toolbar-select").tap() }
        grid.cells.element(boundBy: 0).tap()
        need(el("pill-labels"), "labels pill again")
        el("pill-labels").tap()
        need(el("labelsheet-mode"), "label sheet again")
        XCTAssertFalse(el("labelsheet-undo").exists, "no Undo row in the label sheet")
        shot("b4 sheet without undo")
        app.swipeDown(velocity: .fast)
        sleep(1)
        if el("labelsheet-mode").exists { app.buttons["Clear"].firstMatch.tap(); app.swipeDown(velocity: .fast) }
        el("toolbar-view").tap()
        need(el("view-undo"), "Undo in the View menu")
        shot("b4b view menu undo")
        el("view-undo").tap()
        sleep(3)
        let removes = posts("/label_batch").compactMap { $0["json"] as? [String: Any] }
            .filter { ($0["op"] as? String) == "remove" }.flatMap { ($0["labels"] as? [String]) ?? [] }
        XCTAssertTrue(removes.contains("cowgirl") && removes.contains("lower body"), "one undo took both labels off: \(removes)")
        need(el("batch-count"), "selection after undo")
        print("UNDO", el("batch-count").label)
        XCTAssertEqual(selectedCount(), 2, "the two images are back and selected: \(el("batch-count").label)")
        shot("b5 after undo, images back selected")
    }

    /// Typing in the sheet's search shows matching combos under a Combos header.
    func test87c_SearchShowsCombos() {
        launch()
        openAlbum()
        openSheetOnTwo()
        let field = app.textFields["Search all labels"]
        need(field, "search field")
        field.tap()
        field.typeText("doggy")
        need(text("Combos"), "Combos header in search")
        need(el("labelsheet-recent-doggystyle+lower body"), "saved combo doggy low in results")
        shot("c1 combos in search")
        el("labelsheet-recent-doggystyle+lower body").tap()
        XCTAssertTrue(el("labelsheet-save").label.contains("("), "combo staged: \(el("labelsheet-save").label)")
    }

    /// Hold the labels pill: Recent combos and Pinned combos sections.
    func test87d_LabelPillMenuRecents() {
        launch()
        openAlbum()
        openSheetOnTwo()
        el("labelsheet-tab-Pose").tap()
        el("labelsheet-oral").tap()
        el("labelsheet-tab-Framing").tap()
        el("labelsheet-close up").tap()
        el("labelsheet-save").tap()
        sleep(3)
        if !el("pill-labels").exists { el("toolbar-select").tap() }
        grid.cells.element(boundBy: 2).tap()
        need(el("pill-labels"), "labels pill")
        el("pill-labels").press(forDuration: 1.0)
        need(app.buttons["More label actions"], "hold menu")
        let combo = app.buttons.matching(NSPredicate(format: "label CONTAINS 'close up + oral' OR label CONTAINS 'oral + close up'")).firstMatch
        need(combo, "recent combo in the hold menu")
        shot("d1 hold menu with recent combo")
    }

    /// Jobs tab: live jobs, past jobs by model, pin one, queued images grouped by model with Send.
    func test87e_JobsTab() {
        launch()
        openAlbum()
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        grid.cells.element(boundBy: 1).tap()
        el("pill-more").tap()
        let q = app.buttons["Queue for job"]
        need(q, "Queue for job")
        q.tap()
        sleep(1)
        app.buttons["tab-" + "Jobs"].tap()
        need(el("jobs-live-dev"), "live dev row")
        let send = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'jobs-queue-send-'")).firstMatch
        need(send, "per-model Send")
        shot("e1 jobs tab top")
        send.tap()
        sleep(2)
        let gf = posts("/chargen").compactMap { $0["json"] as? [String: Any] }.first { ($0["cmd"] as? String) == "genfilelist" }
        XCTAssertNotNil(gf, "genfilelist sent")
        let content = ((gf?["args"] as? [String: Any])?["content"] as? String) ?? ""
        XCTAssertEqual(content.split(separator: "\n").count, 2, "the 2 queued paths of that model: \(String(describing: gf))")
        print("QUEUESEND", String(describing: gf))
        let model = el("jobs-past-model-v4.5")
        var tries = 0
        while !model.exists && tries < 8 { app.swipeUp(); tries += 1 }
        need(model, "past jobs v4.5 group")
        let pin = el("jobs-pin-id0000")
        tries = 0
        while !pin.isHittable && tries < 6 { app.swipeUp(); tries += 1 }
        need(pin, "pin button")
        pin.tap()
        sleep(1)
        need(text("Pinned"), "Pinned section")
        shot("e2 past jobs pinned")
    }

    private func mock(_ path: String) -> Any? {
        guard let d = try? Data(contentsOf: URL(string: server + path)!) else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }

    private func pickSort(_ key: String) {
        el("toolbar-sort").tap()
        need(el("sort-" + key), "sort " + key)
        el("sort-" + key).tap()
        sleep(2)
    }

    /// Tags (pose label) sort: the app asks for merged groups (pggroup=count), a header tap closes /
    /// opens its group, the header button collapses / expands all, and collapsed groups still load.
    func test87g_GroupHeadersCollapse() {
        launch(["columns=4"])
        openAlbum("ass pinup")
        pickSort("poselabel")
        let h = el("group-header-average")
        need(h, "average group header (first: groups tie at 150, A-Z)")
        let qs = (mock("/_poseq") as? [[String: [String]]]) ?? []
        XCTAssertTrue(qs.contains { $0["pggroup"]?.first == "count" && ($0["sort"]?.first ?? "").hasPrefix("poselabel") },
                      "grouped sort asked with pggroup=count: \(qs.suffix(2))")
        shot("g1 grouped headers")
        let before = grid.cells.count
        h.tap()
        sleep(1)
        XCTAssertEqual(h.value as? String, "collapsed", "tap closed the group")
        let afterOne = grid.cells.count
        print("GROUPS cells before", before, "after one collapsed", afterOne)
        shot("g2 one group collapsed")
        h.tap()
        sleep(1)
        XCTAssertEqual(h.value as? String, "expanded", "second tap opened it again")
        let all = el("groups-collapse-all")
        need(all, "collapse all button")
        all.tap()
        sleep(3)
        shot("g3 all collapsed")
        XCTAssertEqual(grid.cells.count, 0, "no tiles with every group collapsed")
        need(el("group-header-oral"), "last group header loads while collapsed")
        need(el("group-header-best riz style"), "third group header loads while collapsed")
        need(el("groups-expand-all"), "expand all button")
        el("groups-expand-all").firstMatch.tap()
        sleep(2)
        XCTAssertGreaterThan(grid.cells.count, 0, "expand all brings the tiles back")
        shot("g4 expanded again")
    }

    /// Expand / collapse must never crash or hang: 30k-image album, rapid header taps, collapse all
    /// while pages are still loading, expand all, flings in between. Every step has to finish.
    func test87n_CollapseStress() {
        launch(["columns=4"])
        openAlbum("big ass pinup")
        pickSort("poselabel")
        let h = el("group-header-average")
        need(h, "first group header", timeout: 40)
        var t = Date()
        for _ in 0..<12 { h.tap() }                          // rapid open / close of one group
        print("STRESS 12 header taps", Int(Date().timeIntervalSince(t) * 1000), "ms (XCUITest included)", grid.label)
        // in-app time of the last open / close (the grid reports it): must stay instant on 10,000 images
        let ms = Int(grid.label.replacingOccurrences(of: "toggle ms ", with: "")) ?? -1
        XCTAssertTrue(ms >= 0 && ms < 150, "one open / close of a 10,000-image group took \(ms) ms in the app")
        XCTAssertEqual(h.value as? String, "expanded", "even number of taps leaves it open")
        shot("n1 after rapid taps")
        for round in 0..<3 {
            t = Date()
            need(el("groups-collapse-all"), "collapse all (round \(round))")
            el("groups-collapse-all").firstMatch.tap()
            grid.swipeUp(velocity: .fast)                    // scroll while the other pages load
            print("STRESS collapse all", round, Int(Date().timeIntervalSince(t) * 1000), "ms")
            sleep(2)
            print("STRESS collapse all in-app", round, grid.label)
            XCTAssertTrue(el("group-header-oral").exists && el("group-header-best riz style").exists,
                          "every group header shows at once when all are collapsed (round \(round))")
            shot("n2 collapsed round \(round)")
            t = Date()
            need(el("groups-expand-all"), "expand all (round \(round))")
            el("groups-expand-all").firstMatch.tap()
            for _ in 0..<3 { grid.swipeUp(velocity: .fast) }
            grid.swipeDown(velocity: .fast)
            print("STRESS expand all + flings", round, Int(Date().timeIntervalSince(t) * 1000), "ms")
        }
        XCTAssertEqual(app.state, .runningForeground, "app still running")
        XCTAssertGreaterThan(grid.cells.count, 0, "tiles back after expand all")
        grid.swipeDown(velocity: .fast)
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground, "still running at the end")
        shot("n3 end of stress")
    }

    /// Unlabeled album: style labels (in `rl`) show as grid badges.
    func test87h_UnlabeledBadges() {
        launch(["dict_labelBadges=best riz style:R"])
        let tab = app.buttons["tab-" + "Unlabeled"]
        need(tab, "Unlabeled tab")
        tab.tap()
        let album = app.staticTexts["Best riz"]
        need(album, "Best riz album card")
        album.tap()
        need(grid.cells.firstMatch, "unlabeled grid")
        sleep(2)
        let badge = grid.staticTexts.matching(identifier: "tile-badge").matching(NSPredicate(format: "label == 'R'")).firstMatch
        need(badge, "R badge on an Unlabeled tile")
        shot("h1 unlabeled badges")
    }

    /// A label change whose reply was lost (502) but which the server did apply: the retry pill clears
    /// itself on the next retry instead of ending up "stuck".
    func test87i_StuckRetryClearsWhenApplied() {
        launch(["columns=3"])
        openAlbum()
        _ = mock("/_set?fail502=1")
        el("toolbar-select").tap()
        grid.cells.element(boundBy: 0).tap()
        need(el("pill-labels"), "labels pill")
        el("pill-labels").tap()
        need(el("labelsheet-mode"), "label sheet")
        el("labelsheet-tab-Framing").tap()
        need(el("labelsheet-close up"), "close up chip")
        el("labelsheet-close up").tap()
        el("labelsheet-save").tap()
        let pill = el("retry-pill")
        need(pill, "retry pill after the lost reply", timeout: 30)
        shot("i1 retry pill")
        let sendsBefore = posts("/label_batch").count
        pill.tap()
        var tries = 0
        while pill.exists && tries < 20 { sleep(1); tries += 1 }
        XCTAssertFalse(pill.exists, "pill gone once the server says the label is on")
        XCTAssertEqual(posts("/label_batch").count, sendsBefore, "no second send needed: \(posts("/label_batch").count - sendsBefore)")
        shot("i2 pill cleared")
    }

    /// Each album keeps its own scroll spot: scroll album A, open B, back to A lands where A was.
    func test87j_ScrollMemoryPerAlbum() {
        launch(["columns=3"])
        openAlbum("frontal pinup")
        for _ in 0..<4 { grid.swipeUp(velocity: .fast) }
        sleep(3)
        func top() -> Int { Int(((grid.value as? String) ?? "").replacingOccurrences(of: "top ", with: "")) ?? -1 }
        let a = top()
        XCTAssertGreaterThan(a, 0, "album A scrolled down: \(String(describing: grid.value))")
        shot("j1 album A scrolled")
        openAlbum("prone bone sex")
        sleep(1)
        openAlbum("frontal pinup")
        sleep(3)
        let back = top()
        print("SCROLLMEM", a, back, String(describing: grid.value))
        XCTAssertTrue(back > 0 && abs(back - a) <= 6, "album A opens where it was: saved \(a), now \(back)")
        shot("j2 album A again")
        // and after the app is closed and opened again (new launch = new key order before the fix)
        app.terminate()
        launch(["columns=3"], reset: false)
        openAlbum("prone bone sex")
        openAlbum("frontal pinup")
        sleep(3)
        let relaunched = top()
        print("SCROLLMEM relaunch", a, relaunched)
        XCTAssertTrue(relaunched > 0 && abs(relaunched - a) <= 6, "same spot after a relaunch: saved \(a), now \(relaunched)")
        shot("j3 album A after relaunch")
    }

    /// New labels not in label_groups.txt go to their column by name: "impaint needed ..." -> Inpaint,
    /// "body ..." -> Body (not Other).
    func test87k_NewLabelsAutoColumn() {
        launch()
        openAlbum()
        openSheetOnTwo()
        el("labelsheet-tab-Inpaint").tap()
        need(el("labelsheet-impaint needed brand new"), "new impaint label under Inpaint")
        shot("k1 inpaint column")
        el("labelsheet-tab-Body").tap()
        need(el("labelsheet-body brand new"), "new body label under Body")
        if el("labelsheet-tab-Other").exists {
            el("labelsheet-tab-Other").tap()
            sleep(1)
            XCTAssertFalse(el("labelsheet-body brand new").exists, "not in Other")
            XCTAssertFalse(el("labelsheet-impaint needed brand new").exists, "not in Other")
        }
    }

    /// Searching keeps the columns: the tab row stays, hits sit under their column name, and a tapped
    /// column narrows the search to it.
    func test87l_SearchKeepsColumns() {
        launch()
        openAlbum()
        openSheetOnTwo()
        let field = app.textFields["Search all labels"]
        need(field, "search field")
        field.tap()
        field.typeText("brand")
        need(el("labelsheet-tab-Inpaint"), "columns still shown while searching")
        need(text("Inpaint"), "Inpaint heading over its hits")
        need(el("labelsheet-impaint needed brand new"), "inpaint hit")
        need(el("labelsheet-body brand new"), "body hit")
        shot("l1 search grouped by column")
        el("labelsheet-tab-Body").tap()
        sleep(1)
        XCTAssertTrue(el("labelsheet-body brand new").exists, "body hit kept")
        XCTAssertFalse(el("labelsheet-impaint needed brand new").exists, "Body column narrows the search")
        shot("l2 search narrowed to Body")
    }

    /// Long press with images selected: View selected opens the viewer on only those images; unselecting
    /// one there takes it out of the grid selection.
    func test87m_ViewSelected() {
        launch(["columns=3"])
        openAlbum()
        el("toolbar-select").tap()
        for k in [0, 2, 4] { grid.cells.element(boundBy: k).tap() }
        need(el("batch-count"), "3 selected")
        grid.cells.element(boundBy: 2).press(forDuration: 1.2)
        let item = app.buttons["View selected (3)"]
        need(item, "View selected in the long press menu")
        shot("m1 long press menu")
        item.tap()
        need(el("viewer-filmstrip"), "viewer open")
        sleep(1)
        XCTAssertEqual(el("viewer-filmstrip").cells.count, 3, "only the 3 selected images in the viewer")
        shot("m2 viewer on the selection")
    }

    /// Viewer ... > Labels and quick tags: Add a label is grouped like the label sheet.
    func test87f_ViewerLabelsGrouped() {
        launch()
        openAlbum()
        grid.cells.element(boundBy: 0).tap()
        need(el("viewer-more"), "viewer more")
        el("viewer-more").tap()
        let item = app.buttons["Labels and quick tags"]
        need(item, "Labels and quick tags item")
        item.tap()
        need(el("quick-bad"), "quick tags")
        var tries = 0
        while !text("Framing").exists && tries < 6 { app.swipeUp(); tries += 1 }
        need(text("Framing"), "Framing group header")
        tries = 0
        while !(el("label-add-lower body").isHittable && el("label-add-lower body").frame.maxY < app.frame.maxY - 60) && tries < 4 { app.swipeUp(); tries += 1 }
        need(el("label-add-lower body"), "lower body listed under Framing")
        shot("f1 viewer labels grouped")
        el("label-add-lower body").tap()
        sleep(2)
        let sent = posts("/label").compactMap { $0["json"] as? [String: Any] }
        XCTAssertEqual(sent.count, 1, "one image only: \(sent)")
        XCTAssertEqual(sent.first?["path"] as? String, "/mock/fro/fro000.png")
    }
}
