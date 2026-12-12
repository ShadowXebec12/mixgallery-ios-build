import SwiftUI
import UIKit

// MARK: - Paged grid model

@MainActor
final class GridModel: ObservableObject {
    @Published var rows: [Row] = [] { didSet { rowsVersion &+= 1 } }
    /// Bumped on every change of `rows`, so the grid can tell "same rows" without comparing them all.
    private(set) var rowsVersion = 0
    @Published var total = 0
    @Published var loading = false
    @Published var error: String?
    private var page = 0
    private(set) var done = false
    /// Failed page fetches in a row. A page is retried a few times before the list is called finished
    /// (one timeout used to end the album for good: "the thumbs just stop").
    private var failures = 0
    /// How many tiles the grid lays out: the whole album as soon as page 0 gave the total (Immich-style,
    /// rows fill in as pages arrive), or just the loaded rows once the server has no more.
    var gridTotal: Int { done ? rows.count : max(total, rows.count) }
    /// Bumped on every reload so a page from the old query can't land in the new list.
    private var gen = 0
    private var fetch: (Int) async throws -> ([Row], Int)

    // Random access (Immich's timeline: total known up front, rows loaded by position). After page 0
    // `rows` holds one slot per image of the album; slots not fetched yet are blank rows (empty path).
    // The grid says which rows are on screen (`need`) and only the pages around them are fetched,
    // nearest first, so a jump to the end of a 30k album costs one page, not every page before it.
    static let per = 200
    private(set) var sparse = false
    /// False for views with album headers (they need every row in order): those keep paging in order.
    private var allowSparse: Bool
    private var want: ClosedRange<Int>?
    private var focus = 0
    private var flying = Set<Int>()
    private var tries: [Int: Int] = [:]
    /// Server positions of rows hidden on the phone that the server still sends (Hide after labeling
    /// in a normal album). Sorted. Local slot = server position minus the hidden ones before it, so a
    /// page that lands later goes in the right slots instead of repeating rows (#82).
    private var skip: [Int] = []
    private var skipPaths = Set<String>()

    private func serverIndex(_ i: Int) -> Int {
        var s = i
        for h in skip { if h <= s { s += 1 } else { break } }
        return s
    }

    private func localIndex(_ j: Int) -> Int {
        var n = 0
        for h in skip { if h < j { n += 1 } else { break } }
        return j - n
    }

    // Whole-album thumbnail list (Immich keeps the same thing in a local database): every image path of
    // the view in server order, asked once after page 0. A tile whose page of rows has not landed yet
    // still knows its thumbnail, so it loads right where you stop instead of waiting for the page first.
    private(set) var thumbPaths: [String] = []
    /// Bumped when `thumbPaths` arrives or is dropped, so the grid gives its blank tiles their image.
    @Published private(set) var pathsVersion = 0
    private var pathFetch: (() async throws -> [String])?
    private var pathTries = 0
    /// Where this view's path list is kept on the phone (PathSnapshots), so a relaunch shows the
    /// thumbnails before the server has answered. nil = not kept.
    private var snapKey: String?
    /// The grid shows a saved path list while page 0 is still on its way: no page fetches yet.
    private var previewing = false

    /// Thumbnail path of grid slot `i`, when the list knows it.
    func thumbPath(_ i: Int) -> String? {
        guard !thumbPaths.isEmpty, i >= 0 else { return nil }
        let s = serverIndex(i)
        guard s < thumbPaths.count, !thumbPaths[s].isEmpty else { return nil }
        return thumbPaths[s]
    }

    private var pathBusy = false        // a list is on its way, or waiting for its next try
    private var pathAgain = false       // asked for while busy: the answer under way may be old already

    /// One request at a time. A failed list, or one out of step with the pages, is asked for again after
    /// 0.5, 1, 2, 4, 8 s. It used to stop for good after 3 lists per view, also when they were fine: a few
    /// changes to a big album (new gens, ratings) and tiles further down had no thumbnail until their page came.
    private func loadPaths() {
        guard sparse, let f = pathFetch else { return }
        if pathBusy { pathAgain = true; return }
        pathBusy = true
        pathAgain = false
        let g = gen
        Task { [weak self] in
            let got = try? await f()
            guard let self = self, g == self.gen else { return }
            if let got = got, self.takePaths(got) {
                self.pathTries = 0
                self.pathBusy = false
                if self.pathAgain { self.loadPaths() }
                return
            }
            self.pathTries += 1
            guard self.pathTries <= 5 else {        // the next page that disagrees starts over
                self.pathTries = 0
                self.pathBusy = false
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(250_000_000) << UInt64(self.pathTries))
            guard g == self.gen else { return }
            self.pathBusy = false
            self.loadPaths()
        }
    }

    /// The newest list is always taken: loaded rows win over it, and being a few images off beats blank
    /// tiles. (It had to start with the first loaded row: one new gen at the top of the album and no list
    /// was ever accepted again.) false = its length does not match the pages yet, ask again soon.
    private func takePaths(_ got: [String]) -> Bool {
        if got.isEmpty || !sparse { return true }        // this view has no such list
        if got != thumbPaths {                           // else the saved list was right: nothing to redraw
            if let k = snapKey { PathSnapshots.save(k, got) }
            thumbPaths = got
            pathsVersion &+= 1
        }
        return got.count == rows.count + skip.count
    }

    private func dropPaths() {
        guard !thumbPaths.isEmpty else { return }
        thumbPaths = []
        pathsVersion &+= 1
    }

    init(sparse: Bool = true, fetch: @escaping (Int) async throws -> ([Row], Int),
         paths: (() async throws -> [String])? = nil, snapKey: String? = nil) {
        self.allowSparse = sparse
        self.fetch = fetch
        self.pathFetch = paths
        self.snapKey = paths == nil ? nil : snapKey
    }

    /// "12,345" when every slot is laid out, "400 / 12,345" while paging in order.
    var countText: String {
        sparse ? total.formatted() : "\(rows.count.formatted()) / \(total.formatted())"
    }

    /// Rows `first...last` are on screen: fetch their pages plus one page before and two after.
    func need(_ first: Int, _ last: Int) {
        guard sparse, !rows.isEmpty, !previewing else { return }
        let per = Self.per
        let lo = max(0, serverIndex(max(0, first)) - per) / per
        let hi = max(lo, min(rows.count + skip.count - 1, serverIndex(max(last, first)) + 2 * per) / per)
        let w = lo...hi
        if w != want {
            want = w
            tries = tries.filter { w.contains($0.key) }     // a page that failed is tried again when you come back
        }
        focus = max(0, (first + last) / 2) / per
        pump()
    }

    private func pageBlank(_ pg: Int) -> Bool {
        let a = localIndex(pg * Self.per)
        guard a < rows.count else { return false }
        let b = min(rows.count, max(a + 1, localIndex((pg + 1) * Self.per)))
        return rows[a].isBlank || rows[b - 1].isBlank || rows[a..<b].contains(where: { $0.isBlank })
    }

    private func pump() {
        guard sparse, let w = want else { return }
        while flying.count < 3 {
            let open = w.filter { !flying.contains($0) && (tries[$0] ?? 0) < 3 && pageBlank($0) }
            guard let pg = open.min(by: { abs($0 - focus) < abs($1 - focus) }) else { return }
            flying.insert(pg)
            tries[pg, default: 0] += 1
            Task { await loadPage(pg) }
        }
    }

    private func loadPage(_ pg: Int) async {
        let g = gen
        let got = try? await fetch(pg)
        guard g == gen else { return }
        flying.remove(pg)
        guard let (r, serverTotal) = got else {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self = self, g == self.gen else { return }
                self.pump()
            }
            return
        }
        let per = Self.per, sa = pg * per
        var st = max(serverTotal, 0)
        if r.count < per && sa + r.count < st { st = sa + r.count }  // the list ends here, whatever the total said
        // the server's list changed since the path list was read (length, or this page starts with a
        // different image): ask again. The old list stays until the new one is here, a few images off at
        // most; dropping it blanked every tile whose page was not loaded (a re-sort still drops it, #84)
        if !thumbPaths.isEmpty,
           thumbPaths.count != st || (r.first.map { sa < thumbPaths.count && thumbPaths[sa] != $0.p } ?? false) {
            loadPaths()
        }
        let t = max(0, st - skip.filter { $0 < st }.count)
        if t < rows.count {
            rows.removeSubrange(t...)
        } else if t > rows.count {
            rows.append(contentsOf: [Row](repeating: Row(path: ""), count: t - rows.count))
        }
        if total != t { total = t }
        if skip.isEmpty {
            let n = min(r.count, max(0, rows.count - sa))
            if n > 0 { rows.replaceSubrange(sa..<(sa + n), with: r[0..<n]) }
        } else {
            var out = rows
            for (k, row) in r.enumerated() where !skipPaths.contains(row.p) {
                let li = localIndex(sa + k)
                if li >= 0 && li < out.count { out[li] = row }
            }
            rows = out
        }
        pump()
    }

    /// First row of the unbroken run of loaded rows that holds row `i` (the viewer gets that run).
    func runStart(_ i: Int) -> Int {
        guard i >= 0, i < rows.count else { return 0 }
        var a = i
        while a > 0 && !rows[a - 1].isBlank { a -= 1 }
        return a
    }

    /// Loaded rows from `base` up to the first blank slot after `i`.
    func run(from base: Int, through i: Int) -> [Row] {
        guard sparse else { return rows }
        guard base >= 0, base < rows.count else { return [] }
        var b = min(max(i, base), rows.count - 1)
        while b < rows.count && !rows[b].isBlank { b += 1 }
        if base == 0 && b == rows.count { return rows }
        return Array(rows[base..<b])
    }

    /// Fetch every page that still has a blank slot among `idx`, so a batch action gets every selected
    /// image (a drag-select across pages not loaded yet used to send only the loaded ones: 39 of 60).
    func fill(_ idx: Set<Int>) async {
        guard sparse else { return }
        for _ in 0..<20 {
            let pages = Set(idx.filter { $0 < rows.count && rows[$0].isBlank }.map { serverIndex($0) / Self.per })
            if pages.isEmpty { return }
            let todo = pages.filter { !flying.contains($0) }
            if todo.isEmpty {
                try? await Task.sleep(nanoseconds: 300_000_000)   // someone else is already fetching it
                continue
            }
            for pg in todo.sorted() {
                flying.insert(pg)
                await loadPage(pg)
            }
        }
    }

    /// Indexes of the rows that are loaded (Select all).
    var loadedIndexes: Set<Int> {
        sparse ? Set(rows.indices.filter { !rows[$0].isBlank }) : Set(rows.indices)
    }

    /// Re-sort what is already on screen, so a sort change looks instant while the server answer
    /// is still in flight. Only the keys that can be worked out from the rows themselves; anything
    /// else (mix, prompt id, template, similar prompt) is left to the server.
    func resort(_ spec: String) {
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        let key = parts.first ?? ""
        let asc = parts.count > 1 ? parts[1] == "asc" : true
        let stars = RatingsStore.shared.stars
        func rank(_ r: Row) -> Int { stars[r.p] ?? r.stars ?? 0 }
        switch key {
        case "date":
            rows.sort { asc ? ($0.d ?? 0) < ($1.d ?? 0) : ($0.d ?? 0) > ($1.d ?? 0) }
        case "name":
            rows.sort { let c = $0.n.localizedStandardCompare($1.n)
                        return asc ? c == .orderedAscending : c == .orderedDescending }
        case "seed":
            rows.sort { asc ? ($0.s ?? "") < ($1.s ?? "") : ($0.s ?? "") > ($1.s ?? "") }
        case "rating":
            rows.sort { asc ? rank($0) < rank($1) : rank($0) > rank($1) }
        default:
            break   // mix / pid / t3 / template / character / labels: only the server knows the order
        }
    }

    /// Point the model at a new query (a sort change) without blanking the grid: the rows that are
    /// already there stay visible until the first page of the new order arrives.
    func reload(sparse newSparse: Bool? = nil, fetch newFetch: @escaping (Int) async throws -> ([Row], Int),
                paths newPaths: (() async throws -> [String])? = nil, snapKey newKey: String? = nil) {
        fetch = newFetch
        pathFetch = newPaths
        snapKey = newPaths == nil ? nil : newKey
        previewing = false
        if let s = newSparse { allowSparse = s }
        gen += 1
        page = 0
        done = false
        failures = 0
        error = nil
        flying = []
        tries = [:]
        want = nil
        skip = []
        skipPaths = []
        removedStash = [:]
        // #84 wrong thumbs after a sort change: the old order's path list kept feeding blank tiles
        // until page 0 of the new order landed. Drop it now.
        dropPaths()
        pathTries = 0
        pathBusy = false
        pathAgain = false
        loading = true      // set now: a near-end scroll before the Task starts would append page 0 again (#6)
        Task { await firstPage() }
    }

    /// Page 0 of the current query replaces whatever is shown. With a full first page and more to
    /// come, every other image of the album gets a blank slot right away (random access from here on).
    private func firstPage() async {
        loading = true
        let g = gen
        let f = fetch
        // page 0 goes out at once; meanwhile an empty grid shows this view's saved path list
        // (Immich-style local list): every tile has its thumbnail before the server answers
        let pg0 = Task { try await f(0) }
        if rows.isEmpty, allowSparse, let k = snapKey, let snap = await PathSnapshots.load(k),
           g == gen, rows.isEmpty, snap.count > Self.per {
            total = snap.count
            sparse = true
            previewing = true
            thumbPaths = snap
            rows = [Row](repeating: Row(path: ""), count: snap.count)
            pathsVersion &+= 1
        }
        do {
            let (r, t) = try await pg0.value
            guard g == gen else { return }
            failures = 0
            // keep the saved list of this same view until the fresh one below is here. It used to go when
            // one image was added or rated since, which blanked the screen again right after opening
            let keepSnap = previewing
            previewing = false
            total = t
            sparse = allowSparse && r.count == Self.per && t > r.count
            rows = sparse ? r + [Row](repeating: Row(path: ""), count: t - r.count) : r
            page = r.isEmpty ? 0 : 1
            done = r.isEmpty || r.count >= t
            loading = false
            if !keepSnap && !thumbPaths.isEmpty {
                thumbPaths = []
                pathsVersion &+= 1
            }
            pathTries = 0
            loadPaths()
        } catch {
            guard g == gen else { return }
            // a saved-list preview is not real rows: keep retrying page 0 as if the grid were empty
            let wasPreview = previewing
            previewing = false
            failures += 1
            if failures >= 4 || (!rows.isEmpty && !wasPreview) {
                self.error = error.localizedDescription
                loading = false
            } else {
                // nothing on screen yet: try again shortly (loading stays true, the spinner stays)
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard let self = self, g == self.gen else { return }
                    await self.firstPage()
                }
            }
        }
    }

    func loadFirst() async {
        guard rows.isEmpty, !loading else { return }
        await firstPage()
    }

    /// In-order paging (views with album headers, or a server that sends short pages).
    func loadMore() {
        guard !sparse, !loading, !done else { return }
        loading = true      // set now, not inside the Task, or a second near-end call fetches the same page
        Task { await run() }
    }

    /// Drop rows that no longer belong in this view (for example images that just got labeled).
    /// After a label change: the loaded rows carry the new labels (grid captions, borders). One rows write.
    func updateLabels(paths: Set<String>, labels: [String], add: Bool) {
        guard !paths.isEmpty, !labels.isEmpty, rows.contains(where: { paths.contains($0.p) }) else { return }
        var r = rows
        for i in r.indices where !r[i].isBlank && paths.contains(r[i].p) {
            if add {
                for l in labels where !r[i].labels.contains(l) { r[i].labels.append(l) }
                if var rl = r[i].rl { for l in labels where !rl.contains(l) { rl.append(l) }; r[i].rl = rl }
            } else {
                r[i].labels.removeAll { labels.contains($0) }
                r[i].rl?.removeAll { labels.contains($0) }
            }
        }
        rows = r
    }

    /// #85: labels changed in DOpus (LabelSync): loaded rows of those files take the server's list.
    /// `poseOnly` (Unlabeled albums): tiles show an image's real pose labels in place of its WD tagger guess.
    func syncLabels(_ changes: [String: [String: [String]]], poseOnly: Bool) {
        guard !changes.isEmpty else { return }
        var r = rows
        var hit = false
        for i in r.indices where !r[i].isBlank {
            guard let c = LabelSync.match(r[i].p, changes) else { continue }
            if poseOnly {
                // #87: every real label (badges) follows DOpus too
                if let l = c["l"], l != (r[i].rl ?? []) { r[i].rl = l.isEmpty ? nil : l; hit = true }
                guard let p = c["p"], !p.isEmpty, p != r[i].labels || r[i].wd else { continue }
                r[i].labels = p
                r[i].wd = false
                hit = true
            } else if let l = c["l"], l != r[i].labels {
                r[i].labels = l
                hit = true
            }
        }
        if hit { rows = r }
    }

    /// `serverKeeps`: the server still lists these images in this view (Hide after labeling in a normal
    /// album). Their server positions are remembered so pages loaded later still line up (#82).
    func remove(paths: Set<String>, serverKeeps: Bool = false) {
        // remember what goes, so a label Undo can put it back (restore)
        if removedStash.count > 5000 { removedStash = [:] }
        for i in rows.indices where !rows[i].isBlank && paths.contains(rows[i].p) {
            removedStash[rows[i].p] = (i, rows[i], sparse && serverKeeps ? serverIndex(i) : nil)
        }
        if sparse && serverKeeps {
            let gone = rows.indices.filter { !rows[$0].isBlank && paths.contains(rows[$0].p) }
            let pos = gone.map { serverIndex($0) }
            skip = Array(Set(skip + pos)).sorted()
            gone.forEach { skipPaths.insert(rows[$0].p) }
        }
        // the server drops these too (Unlabeled / untagged / unrated views): keep the path list in step
        if !serverKeeps && !thumbPaths.isEmpty { thumbPaths.removeAll { paths.contains($0) } }
        let before = rows.count
        rows.removeAll { !$0.isBlank && paths.contains($0.p) }
        total = max(0, total - (before - rows.count))
        tries = [:]         // slots moved up: a page that now has a blank slot at its end is fetched again
    }

    /// Rows taken out by `remove` (path -> local slot, row, server position when the server kept it)
    private var removedStash: [String: (slot: Int, row: Row, server: Int?)] = [:]

    /// Label Undo: rows `remove` took out come back where they were (as far as later removals allow).
    func restore(paths: Set<String>) {
        let back = paths.compactMap { p in removedStash[p].map { (p, $0) } }.sorted { $0.1.slot < $1.1.slot }
        guard !back.isEmpty else { return }
        var r = rows
        var pathsChanged = false
        for (p, e) in back {
            removedStash[p] = nil
            if r.contains(where: { $0.p == p }) { continue }
            var at = e.slot
            if let sv = e.server {
                skip.removeAll { $0 == sv }
                skipPaths.remove(p)
                at = localIndex(sv)
            } else if !thumbPaths.isEmpty && !thumbPaths.contains(p) {
                thumbPaths.insert(p, at: min(e.slot, thumbPaths.count))
                pathsChanged = true
            }
            r.insert(e.row, at: min(max(at, 0), r.count))
            total += 1
        }
        rows = r
        tries = [:]
        if pathsChanged { pathsVersion &+= 1 }
    }

    private func run() async {
        loading = true
        let g = gen
        defer { if g == gen { loading = false } }
        do {
            let (r, t) = try await fetch(page)
            guard g == gen else { return }
            total = t
            failures = 0
            if r.isEmpty {
                done = true
            } else {
                // never show an image twice, whatever paging or the server does (#6)
                var seen = Set(rows.map { $0.p })
                rows.append(contentsOf: r.filter { seen.insert($0.p).inserted })
                page += 1
                if rows.count >= t { done = true }
            }
        } catch {
            guard g == gen else { return }
            failures += 1
            if failures >= 4 {
                self.error = error.localizedDescription
                done = true
            } else {
                // try the same page again shortly (loading is false again by then)
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard let self = self, g == self.gen else { return }
                    self.loadMore()
                }
            }
        }
    }
}

struct Opened: Identifiable {
    let index: Int
    var autoplay = false
    /// First row of the loaded run the viewer was opened on: the viewer's row 0 is the grid's row `base`.
    var base = 0
    /// #87 "View selected": the viewer shows only these grid rows (viewer row k = grid row only[k])
    var only: [Int]? = nil
    /// #93: the selected rows as they were when View selected opened, so labeling there (which can
    /// drop an image from the grid, e.g. Unlabeled or a label filter) never empties the viewer
    var onlyRows: [Row] = []
    /// One open of the viewer: if SwiftUI rebuilds the viewer while it is open (a label change or
    /// sheet re-renders the screen), it resumes on the image you were on, not the start (#74 item 14)
    let token = UUID()
    var id: String { "\(index)-\(autoplay)-\(only?.count ?? -1)" }
}

// MARK: - A source's screen: filter chips + grid + toolbar (filters, select, view options)

struct SourceView: View {
    @Binding var source: Source
    var onOpenMixCards: (() -> Void)? = nil
    /// Screens that host their own drawer (Unlabeled album): sidebar button at the far left
    var onSidebar: (() -> Void)? = nil
    /// Screens whose filters live elsewhere (Unlabeled album options): the filter circle opens them
    var onFiltersTap: (() -> Void)? = nil

    @State private var selecting = false
    @State private var autoplay = false
    @State private var showFilters = false
    @State private var showAlbumInfo = false
    @AppStorage("thumbShape") private var shapeRaw = ThumbShape.tall.rawValue
    @AppStorage("columns") private var columns = 3
    @AppStorage("tileButtons") private var tileButtons = false
    @AppStorage("showCount") private var showCount = true
    @AppStorage("pinFilters") private var pinFilters = false
    @AppStorage("tileCaptions") private var tileCaptions = false
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @ObservedObject private var labelUndo = LabelUndo.shared
    @State private var promptRoute: PromptRoute?
    @State private var showPoses = false

    private var shape: ThumbShape { ThumbShape(rawValue: shapeRaw) ?? .tall }

    var body: some View {
        VStack(spacing: 0) {
            if source.kind == .posetag && !PosePick.shared.tags.isEmpty { PosePickChips() }
            if source.filter.isActive {
                // #104: a chip's x also updates "Keep filters when switching albums" (as the sheet's
                // Apply does), or the removed filter came back on the next album
                FilterChips(filter: Binding(get: { source.filter }, set: { f in
                    source.filter = f
                    if pinFilters && onFiltersTap == nil { PinnedFilters.save(f) }
                }))
            }
            GridScreen(source: source, shape: shape, columns: columns, tileButtons: tileButtons, showCount: showCount,
                       captions: tileCaptions,
                       selecting: $selecting, autoplay: $autoplay, onViewerFilter: applyViewerFilter,
                       onSwipeUp: nil)  // #84: Filters opens from its button only
                // Identity deliberately ignores the sort: a sort change must not tear the grid
                // down and refetch from an empty screen, it re-orders what is already loaded.
                .id(source.identityIgnoringSort)
        }
        .navigationTitle(source.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if let sb = onSidebar {
                    Button { sb() } label: { Image(systemName: "sidebar.left") }
                        .accessibilityIdentifier("toolbar-sidebar")
                }
            }
            // Sort sits on the left of the title, next to the sidebar / back button.
            ToolbarItem(placement: .navigationBarLeading) {
                if source.supportsSort { sortMenu }
            }
            // Filters sits where the pose drawer (figure) icon was; the drawer lives in the sidebar (#74 item 1)
            ToolbarItem(placement: .navigationBarLeading) {
                if source.supportsFilters || source.kind == .posetag || onFiltersTap != nil {
                    Button { if let f = onFiltersTap { f() } else { showFilters = true } } label: {
                        Image(systemName: source.filter.isActive ? "line.3.horizontal.decrease.circle.fill"
                                                                 : "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityIdentifier("toolbar-filters")
                }
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                // tap = select mode on/off; hold = bring back the last selection
                Menu {
                    Button {
                        NotificationCenter.default.post(name: .restoreSelection, object: nil)
                    } label: {
                        Label("Restore last selection (\(SelectionMemory.paths.count))", systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(SelectionMemory.paths.isEmpty)
                } label: {
                    Image(systemName: selecting ? "checkmark.circle.fill" : "checkmark.circle")
                } primaryAction: { selecting.toggle() }
                .accessibilityIdentifier("toolbar-select")
                viewOptions
            }
        }
        .sheet(isPresented: $showFilters) {
            FilterSheet(source: source) { s in
                source = s
                if pinFilters { PinnedFilters.save(s.filter) }
            }
        }
        .sheet(isPresented: $showAlbumInfo) {
            if let a = source.albumName {
                NavigationStack { AlbumWikiView(album: a, labels: source.filter.include, embedded: true) }
            }
        }
        .onChange(of: source) { _ in selecting = false }
        // prompt id chip in the viewer: same-prompt images in their own screen on top, so Back
        // returns to this grid exactly as it was (filters and scroll untouched)
        .sheet(isPresented: $showPoses) {
            PosesDrawer { s in
                // let the drawer close first, then open the results on top (Back returns here)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { promptRoute = PromptRoute(source: s) }
            }
        }
        .fullScreenCover(item: $promptRoute) { r in
            PromptIdScreen(start: r.source) { promptRoute = nil }
        }
    }

    /// A chip tapped in the viewer (pose label, mix id, character, prompt id): its images open in a
    /// screen on top with Back (#70), so this grid keeps its filters and scroll position. A view that
    /// cannot be filtered (a mix's samples, a fixed list of images) searches every album instead.
    /// Chips only narrow the view you are in (album, label, Poses drawer, Unlabeled album), never
    /// jump to every album. Only views with nothing to narrow (a mix's samples, a fixed list)
    /// fall back to all albums.
    private func applyViewerFilter(_ f: ViewerFilter) {
        if case .everywhere(let inner) = f {
            // chip > Everywhere: the same pick across every album of this version
            var g = Source(kind: .global, name: "", v3: source.v3, v5: source.v5, col: source.col)
            switch inner {
            case .mix(let id): g.filter.mixes = [id]
            case .char(let c): g.filter.chars = [c]
            case .label(let l): g.filter.include = [l]
            case .prompt(let fz): g.filter.pids = [fz]
            case .everywhere: break
            }
            promptRoute = PromptRoute(source: g)
            return
        }
        var s = source
        if case .label(let l) = f, s.kind == .label, s.pose == nil {
            s = Source(kind: .label, name: l, v3: source.v3, v5: source.v5, col: source.col)     // a label view not tied to an album shows one label
        } else if case .label(let l) = f, s.kind == .posetag {
            var t = s.tags ?? []
            if !t.contains(l) { t.append(l) }
            s.tags = t
            s.filter.labelOr = false                                             // pose tag AND the tapped label
        } else {
            if !s.supportsFilters && s.kind != .posetag && s.kind != .xalbum {
                s = Source(kind: .global, name: "", v3: source.v3, v5: source.v5, col: source.col)
            }
            switch f {
            case .mix(let id):
                s.filter.mixes = [id]
                s.filter.pids = []
            case .char(let c):
                s.filter.chars = [c]
            case .label(let l):
                s.filter.exclude.removeAll { $0 == l }
                if !s.filter.include.contains(l) { s.filter.include.append(l) }
            case .prompt(let fz):
                s.filter.pids = [fz]
            case .everywhere:
                break               // handled at the top
            }
        }
        promptRoute = PromptRoute(source: s)
    }

    /// Sort has its own button on the left of the title (it is not part of the filter sheet).
    private var sortMenu: some View {
        Menu {
            ForEach(SortOption.all, id: \.key) { o in
                Button { source.filter.sort = o.key } label: {
                    if source.filter.sort == o.key {
                        Label(o.title, systemImage: "checkmark")
                    } else {
                        Text(o.title)
                    }
                }
                .accessibilityIdentifier("sort-" + o.key)
            }
        } label: {
            Image(systemName: source.filter.sort.isEmpty ? "arrow.up.arrow.down.circle" : "arrow.up.arrow.down.circle.fill")
        }
        .accessibilityIdentifier("toolbar-sort")
    }

    /// The top-right settings popup: card view and the other view options.
    private var viewOptions: some View {
        Menu {
            Picker("Thumbnails", selection: $shapeRaw) {
                ForEach(ThumbShape.allCases) { s in Label(s.title, systemImage: s.symbol).tag(s.rawValue) }
            }
            Picker("Columns", selection: $columns) {
                ForEach(1...8, id: \.self) { n in Text("\(n) columns").tag(n) }
            }
            .pickerStyle(.menu)
            Toggle("Buttons over images", isOn: $tileButtons)
            Toggle("Labels over images", isOn: $tileCaptions)
            Toggle("Show image count", isOn: $showCount)
            if let open = onOpenMixCards {
                Button { open() } label: { Label("Mix card view", systemImage: "square.grid.2x2") }
            }
            Button {
                NotificationCenter.default.post(name: .refreshGrid, object: nil)
            } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            // #87: the only Undo for label changes (was a row in the label sheet, too easy to hit)
            if let last = labelUndo.lastAction.first {
                Button {
                    NotificationCenter.default.post(name: .undoLabels, object: nil)
                } label: {
                    Label("Undo " + labelUndo.lastAction.flatMap { $0.labels }.joined(separator: " + ")
                          + " (\(last.paths.count))", systemImage: "arrow.uturn.backward")
                }
                .accessibilityIdentifier("view-undo")
            }
            Divider()
            Button { autoplay = true } label: { Label("Slideshow", systemImage: "play.rectangle") }
            Button { bookmarks.toggle(source) } label: {
                Label(bookmarks.contains(source) ? "Remove bookmark" : "Bookmark this view",
                      systemImage: bookmarks.contains(source) ? "bookmark.fill" : "bookmark")
            }
            Toggle("Keep filters when switching albums", isOn: $pinFilters)
            if source.albumName != nil {
                Button { showAlbumInfo = true } label: { Label("Album tags and random prompt", systemImage: "info.circle") }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .accessibilityIdentifier("toolbar-view")
    }
}

// MARK: - Prompt id view (opened from the viewer's prompt chip)

struct PromptRoute: Identifiable {
    let id = UUID()
    let source: Source
}

struct PromptIdScreen: View {
    @State private var source: Source
    @State private var trail: [Source] = []          // #106 back menu
    @ObservedObject private var history = AlbumHistory.shared
    let onBack: () -> Void

    init(start: Source, onBack: @escaping () -> Void) {
        _source = State(initialValue: start)
        self.onBack = onBack
    }

    var body: some View {
        NavigationStack {
            SourceView(source: $source)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        // #106: tap = back (as before); hold = views opened from here + recent albums / searches
                        Menu {
                            if !trail.isEmpty {
                                Section("Back in this screen") {
                                    ForEach(Array(trail.enumerated().reversed()), id: \.offset) { i, s in
                                        Button(s.title) { source = s; trail.removeSubrange(i...) }
                                    }
                                }
                            }
                            Section("Recent views") {
                                ForEach(Array(history.items.filter { $0.source.identityIgnoringSort != source.identityIgnoringSort }.prefix(12))) { e in
                                    Button { trail.append(source); source = e.source } label: {
                                        Label(e.source.title, systemImage: AlbumHistory.icon(e.source))
                                    }
                                }
                            }
                        } label: {
                            Label("Back", systemImage: "chevron.backward")
                        } primaryAction: {
                            if let t = trail.popLast() { source = t } else { onBack() }
                        }
                        .accessibilityIdentifier("prompt-back")
                    }
                }
        }
        // swipe right from the left edge = Back, like a pushed screen
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
            if g.startLocation.x < 30 && g.translation.width > 80 && abs(g.translation.width) > abs(g.translation.height) * 2 {
                onBack()
            }
        })
    }
}

/// Makes a fullScreenCover see-through, so what is behind it shows while the viewer is dragged away.
struct ClearCoverBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        DispatchQueue.main.async {
            v.superview?.superview?.backgroundColor = .clear
        }
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

// MARK: - Active filter chips (tap the x to drop one)

struct FilterChips: View {
    @Binding var filter: FilterState

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(filter.include, id: \.self) { v in chip("+ " + v, .green) { filter.include.removeAll { $0 == v } } }
                ForEach(filter.exclude, id: \.self) { v in chip("- " + v, .red) { filter.exclude.removeAll { $0 == v } } }
                ForEach(filter.chars, id: \.self) { v in chip(v, .gray) { filter.chars.removeAll { $0 == v } } }
                ForEach(filter.series, id: \.self) { v in chip(v, .gray) { filter.series.removeAll { $0 == v } } }
                ForEach(filter.mixes, id: \.self) { v in chip("mix " + v, .gray) { filter.mixes.removeAll { $0 == v } } }
                ForEach(filter.chunks, id: \.self) { v in chip(v, .gray) { filter.chunks.removeAll { $0 == v } } }
                ForEach(filter.styles, id: \.self) { v in chip(v, .gray) { filter.styles.removeAll { $0 == v } } }
                ForEach(filter.qt, id: \.self) { v in chip("tag " + v, .green) { filter.qt.removeAll { $0 == v } } }
                ForEach(filter.qtExclude, id: \.self) { v in chip("not " + v, .red) { filter.qtExclude.removeAll { $0 == v } } }
                ForEach(filter.pids, id: \.self) { v in chip("prompt " + v, .gray) { filter.pids.removeAll { $0 == v } } }
                if !filter.nameq.isEmpty { chip("name: " + filter.nameq, .gray) { filter.nameq = "" } }
                if !filter.hashq.isEmpty { chip("hash: " + filter.hashq, .gray) { filter.hashq = "" } }
                if filter.fav { chip("favorites", .gray) { filter.fav = false } }
                if filter.untagged { chip("untagged only", .gray) { filter.untagged = false } }
                if filter.hidePosed == true { chip("no pose labels", .gray) { filter.hidePosed = nil } }
        if filter.hideMoved == true { chip("not moved", .gray) { filter.hideMoved = nil } }
                if !filter.dateFrom.isEmpty || !filter.dateTo.isEmpty {
                    chip(filter.dateFrom + " .. " + filter.dateTo, .gray) { filter.dateFrom = ""; filter.dateTo = "" }
                }
                if !filter.sort.isEmpty { chip("sort: " + SortOption.title(filter.sort), .gray) { filter.sort = "" } }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .background(Color(white: 0.07))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("filter-chips")
    }

    private func chip(_ text: String, _ tint: Color, _ remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 5) {
                Text(text).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(tint == .green ? Color(red: 0.12, green: 0.37, blue: 0.18)
                        : (tint == .red ? Color(red: 0.48, green: 0.14, blue: 0.14) : Color.white.opacity(0.14)),
                        in: Capsule())
            .foregroundColor(.white)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chip-" + text)
    }
}

// MARK: - Grid + selection + batch actions

struct GridScreen: View {
    let source: Source
    let shape: ThumbShape
    let columns: Int
    let tileButtons: Bool
    let showCount: Bool
    var captions = false
    @Binding var selecting: Bool
    @Binding var autoplay: Bool
    var onViewerFilter: (ViewerFilter) -> Void
    var onSwipeUp: (() -> Void)? = nil

    @StateObject private var model: GridModel
    @ObservedObject private var ratings = RatingsStore.shared
    @ObservedObject private var undo = LabelUndo.shared
    @ObservedObject private var groups = LabelGroups.shared
    @AppStorage("selectionBarStyle") private var barStyle = "pill"
    @Environment(\.tabTag) private var tabTag
    @State private var showPresetPicker = false
    @ObservedObject private var retry = LabelRetry.shared
    @ObservedObject private var hiddenCounts = HiddenCounts.shared
    @State private var opened: Opened?
    @State private var selected: Set<Int> = []
    @State private var hadSelection = false     // a selection existed since select mode started
    @State private var toast: String?
    @State private var showLabelPicker = false
    @State private var showPosePicker = false
    @State private var showRemoveLabelPicker = false
    @State private var showAlbumPicker = false
    /// #94: grid long press "Add to Immich album" sends just this image, not the selection
    @State private var immichOnly: [String]?
    @State private var slidePlay: SlidePlay?
    @State private var revealPath: String?
    @State private var revealToken = 0
    @State private var showSaveSlides = false
    @State private var slideName = ""
    @State private var showGen = false
    @State private var noteRows: [Row]?      // #106 Note sheet open on these rows
    @State private var moveRows: [Row]?      // #106 Move on PC sheet open on these rows
    @State private var pendingRemoval: Set<String> = []
    @State private var removedSinceBatch = 0
    @State private var sheetCurrent: Set<String>?   // real labels of the selection (Unlabeled albums)
    @State private var sheetHave: [String: Int]?    // label -> images having it (Unlabeled albums, Swap pose)
    @State private var captionTick = 0          // +1 once label_groups.txt is in: captions need its groups

    init(source: Source, shape: ThumbShape, columns: Int, tileButtons: Bool, showCount: Bool, captions: Bool = false,
         selecting: Binding<Bool>, autoplay: Binding<Bool>, onViewerFilter: @escaping (ViewerFilter) -> Void = { _ in },
         onSwipeUp: (() -> Void)? = nil) {
        self.onViewerFilter = onViewerFilter
        self.onSwipeUp = onSwipeUp
        self.source = source
        self.shape = shape
        self.columns = columns
        self.tileButtons = tileButtons
        self.showCount = showCount
        self.captions = captions
        _selecting = selecting
        _autoplay = autoplay
        _model = StateObject(wrappedValue: GridModel(sparse: gridSparse(source, source.filter.sort),
                                                   fetch: { page in try await gridFetch(source, page) },
                                                   paths: { try await fetchPaths(source) },
                                                   snapKey: PathSnapshots.key(source)))
    }

    var body: some View {
        ZStack {
            GridRepresentable(rows: model.rows,
                              shape: shape,
                              columns: columns,
                              tileButtons: tileButtons,
                              isV3: source.v3,
                              ratingsVersion: ratings.version + (captions ? 1_000_000 : 0) + captionTick * 2_000_000,
                              selecting: selecting,
                              selected: $selected,
                              onOpen: { i in
                                  API.v5 = source.v5 == true      // the viewer's lookups follow this view's version
                                  opened = Opened(index: i, base: model.runStart(i))
                              },
                              onNearEnd: { model.loadMore() },
                              onNeed: { a, b in model.need(a, b) },
                              onBeginSelect: { i in selected.insert(i); selecting = true },
                              onFavToggle: { i in toggleFav(i) },
                              onSwipeUp: onSwipeUp,
                              onCopied: { m in toast = m },
                              onTopChanged: { p, i in SessionState.saveAnchor(p, index: i, for: source) },
                              restoreTo: SessionState.anchor(for: source),
                              restoreIndex: SessionState.anchorIndex(for: source),
                              groupByAlbum: (source.isIdSearch && source.filter.sort.isEmpty)
                                  || labelSortKey(source.filter.sort) != nil || searchGrouped(source),
                              starBadges: true,      // #99: rated images show their stars in every grid
                              groupList: poseGroupKey(source).flatMap { PoseGroupStore.shared.get($0) },
                              onMenuAction: { id, i in gridMenuAction(id, i) },
                              revealPath: revealPath,
                              revealToken: revealToken,
                              rowsVersion: model.rowsVersion,
                              total: model.gridTotal,
                              sparse: model.sparse,
                              thumbPathAt: { i in model.thumbPath(i) },
                              pathsVersion: model.pathsVersion,
                              canPin: source.pinView != nil,
                              onSelectGroup: { r in selectGroup(r) })
            if model.rows.isEmpty {
                if let e = model.error {
                    Text(e).foregroundColor(.secondary).multilineTextAlignment(.center).padding()
                } else if model.loading {
                    ProgressView()
                } else {
                    Text("No images").foregroundColor(.secondary)
                }
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if showCount && model.total > 0 && !selecting {
                    Text(model.countText + hiddenNote)
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("grid-count")
                }
                if selecting { if barStyle == "classic" { batchBar } else { pillBar } }
            }
            .padding(.bottom, 8)
        }
        .overlay(alignment: .bottomLeading) {
            // "Labeled N · Undo" for 10 s after a label change; orange pill while label changes wait to retry
            VStack(alignment: .leading, spacing: 6) {
                if let u = undo.pill, !selecting {
                    Button {
                        Task { @MainActor in show(await undo.undoLast()) }
                    } label: {
                        Text((u.op == "add" ? "Labeled " : "Unlabeled ") + "\(u.paths.count) · Undo")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Color(white: 0.2), in: Capsule())
                            .foregroundColor(.white)
                    }
                    .accessibilityIdentifier("undo-pill")
                }
                if !retry.items.isEmpty {
                    HStack(spacing: 6) {
                        Button {
                            Task { @MainActor in await retry.tick(force: true) }
                        } label: {
                            Text(retry.stuck > 0 ? "\(retry.stuck) label change(s) stuck · retry"
                                                 : "\(retry.waiting) label change(s) waiting · retry")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Color.orange.opacity(0.85), in: Capsule())
                                .foregroundColor(.black)
                        }
                        .accessibilityIdentifier("retry-pill")
                        if retry.stuck > 0 {
                            // gives up on the stuck ones for good (changes still waiting are kept)
                            Button {
                                let n = retry.stuck
                                retry.discardStuck()
                                show("Discarded \(n) stuck label change(s)")
                            } label: {
                                Text("Discard")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Color.red.opacity(0.85), in: Capsule())
                                    .foregroundColor(.white)
                            }
                            .accessibilityIdentifier("retry-discard")
                        }
                    }
                }
            }
            .padding(.leading, 10).padding(.bottom, selecting ? 120 : 40)
        }
        .overlay(alignment: .top) {
            if let t = toast {
                Text(t).font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .accessibilityIdentifier("grid-toast")
                    .allowsHitTesting(false)
            }
        }
        // Sort change: the grid keeps showing the old order until the server's first page of the
        // new order arrives, then swaps in one go. (Re-sorting the ~200 loaded rows first showed a
        // wrong "newest" that then reshuffled when the real page landed - #73.)
        .onChange(of: source.filter.sort) { newSort in
            SessionState.saveSort(newSort, for: source)     // per-album sort, reused next time it opens
            // onChange gets the view state from BEFORE the change: `source` still has the old sort,
            // so build the request from newSort (else every change fetched the previous sort)
            var src = source
            src.filter.sort = newSort
            model.reload(sparse: gridSparse(src, newSort), fetch: { page in try await gridFetch(src, page) },
                         paths: { try await fetchPaths(src) }, snapKey: PathSnapshots.key(src))
        }
        .task {
            await model.loadFirst()
            await ratings.refresh()
        }
        .task {
            await LabelGroups.shared.loadFile()
            captionTick += 1
        }
        // the shared version flag follows the view on screen (fetches no longer set it)
        .onAppear {
            API.v5 = source.v5 == true
            if tabTag >= 0 { TabGridVersion.byTab[tabTag] = API.v5 }   // restored on a switch back to this tab
        }
        .onChange(of: selecting) { on in if !on { selected = []; hadSelection = false } }
        // #79: once a selection is cleared (after labeling, Clear, the X) the "0 selected" bar is
        // pointless, so select mode ends; opening select mode with nothing picked keeps it
        .onReceive(NotificationCenter.default.publisher(for: .restoreSelection)) { _ in
            let want = Set(SelectionMemory.paths)
            let idx = Set(model.rows.indices.filter { !model.rows[$0].isBlank && want.contains(model.rows[$0].p) })
            if idx.isEmpty { show("Last selection is not in this view"); return }
            selecting = true
            selected = idx
            if idx.count < want.count { show("Restored \(idx.count) of \(want.count) (rest not loaded or gone)") }
        }
        .onChange(of: selected) { s in
            if !s.isEmpty { SelectionMemory.paths = selectedRows.map { $0.p } }
            if !s.isEmpty { hadSelection = true }
            else if hadSelection { hadSelection = false; selecting = false }
        }
        .onChange(of: autoplay) { on in
            guard on else { return }
            if !model.rows.isEmpty {
                let k = selected.min() ?? 0
                let i = k < model.rows.count && !model.rows[k].isBlank ? k : 0
                opened = Opened(index: i, autoplay: true, base: model.runStart(i))
            }
            autoplay = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .genStatus)) { n in
            if opened == nil, let t = n.userInfo?["text"] as? String { show(t) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .undoLabels)) { _ in
            undoAndReselect()
        }
        .onReceive(NotificationCenter.default.publisher(for: .refreshGrid)) { _ in
            // View menu > Refresh: labels, label groups and this grid fetched again
            let src = source
            Task { @MainActor in
                await LabelGroups.shared.reload()
                captionTick += 1
            }
            model.reload(fetch: { page in try await gridFetch(src, page) }, paths: { try await fetchPaths(src) }, snapKey: PathSnapshots.key(src))
            show("Refreshing...")
        }
        .onReceive(NotificationCenter.default.publisher(for: .excludePresetsChanged)) { _ in
            let src = source
            model.reload(fetch: { page in try await gridFetch(src, page) }, paths: { try await fetchPaths(src) }, snapKey: PathSnapshots.key(src))
        }
        .onReceive(NotificationCenter.default.publisher(for: .imagesRated)) { n in
            guard source.hidesRated, let ps = n.userInfo?["paths"] as? [String] else { return }
            pendingRemoval.formUnion(ps)
            if opened == nil { flushRemovals() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .imagesLabeled)) { n in
            // Unlabeled / untagged views drop images that got a real label; Filters > "Hide after
            // labeling" drops any image that got any label, in every view
            let real = (n.userInfo?["real"] as? Bool) ?? true
            // #84: labels changed in the single viewer show on the grid tiles right away
            if let ps = n.userInfo?["paths"] as? [String] {
                if let a = n.userInfo?["adds"] as? [String], !a.isEmpty { model.updateLabels(paths: Set(ps), labels: a, add: true) }
                if let r = n.userInfo?["removes"] as? [String], !r.isEmpty { model.updateLabels(paths: Set(ps), labels: r, add: false) }
            }
            // #106: only the label types picked in "Hide after labeling" hide the image
            let hides = (n.userInfo?["adds"] as? [String]).map { HideTypes.hides($0) } ?? true
            guard (source.hidesLabeled && real) || (Prefs.hideAfterLabel && hides),
                  let ps = n.userInfo?["paths"] as? [String] else { return }
            pendingRemoval.formUnion(ps)
            if opened == nil { flushRemovals() }      // while the viewer is open, wait until it closes
        }
        .onReceive(NotificationCenter.default.publisher(for: .labelsSynced)) { n in
            // #85: labels set in DOpus show on the loaded tiles without a refresh
            if let c = n.userInfo?["changes"] as? [String: [String: [String]]] {
                model.syncLabels(c, poseOnly: source.kind == .xalbum)
            }
        }
        .onChange(of: opened == nil) { closed in if closed { flushRemovals() } }
        .fullScreenCover(item: $slidePlay) { p in
            ViewerRepresentable(rows: p.rows, start: 0, isV3: p.v3, autoplay: true, onClose: { slidePlay = nil })
                .ignoresSafeArea()
        }
        .alert("Save as slideshow", isPresented: $showSaveSlides) {
            TextField("Name", text: $slideName)
            Button("Save") {
                let paths = selectedRows.map { $0.p }
                let n = slideName
                Task { @MainActor in show(await Slideshows.save(name: n, paths: paths)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(selected.count) images, saved to temp file lists, mix gallery slideshow txts")
        }
        .fullScreenCover(item: $opened) { o in
            // the viewer gets the unbroken run of loaded rows around the opened image; its row 0 is
            // the grid's row o.base, so every index crossing over is shifted by that
            if let only = o.only {
                selectedViewer(o, only)
            } else {
            let vrows = model.run(from: o.base, through: o.index)
            let vend = o.base + vrows.count
            ViewerRepresentable(rows: vrows, start: o.index - o.base, isV3: source.v3,
                                allLabels: source.kind == .xalbum, autoplay: o.autoplay,
                                session: o.token,
                                pose: source.albumName ?? "",
                                selected: Set(selected.compactMap { $0 >= o.base && $0 < vend ? $0 - o.base : nil }),
                                onSelectionChanged: { s in
                                    selected = Set(s.map { $0 + o.base })
                                        .union(selected.filter { $0 < o.base || $0 >= vend })
                                    if !s.isEmpty { selecting = true }
                                },
                                onFilter: { f in
                                    opened = nil
                                    // let the viewer finish closing before the grid behind it is replaced
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onViewerFilter(f) }
                                },
                                onClose: { opened = nil },
                                onNearEnd: { model.loadMore(); model.need(vend, vend) },
                                moreAfter: vend < model.rows.count || !model.done,
                                onCloseAt: { i in
                                    let k = i + o.base
                                    if k < model.rows.count { revealPath = model.rows[k].p; revealToken += 1 }
                                })
                .ignoresSafeArea()
                .background(ClearCoverBackground())   // the grid shows through while swiping to close
            }
        }
        .sheet(isPresented: $showLabelPicker) {
            // same grouped sheet as the viewer (label_groups.txt tabs, Recent): a check = on every selected image
            // #87: no Undo row here any more (View menu > Undo)
            TabbedLabelSheet(current: sheetCurrent ?? commonLabels, have: sheetHave ?? labelCounts) { adds, removes in
                let b = UUID().uuidString     // one Save = one undo step
                if !adds.isEmpty { batchLabel(adds, "add", batch: b) }
                if !removes.isEmpty { batchLabel(removes, "remove", batch: b) }
            }
        }
        .sheet(isPresented: $showRemoveLabelPicker) {
            LabelPickerSheet(v3: source.v3, title: "Remove label") { label in batchLabel(label, "remove") }
        }
        .sheet(isPresented: $showAlbumPicker) {
            AlbumPickerSheet { names in batchImmich(names, paths: immichOnly) }
                .onDisappear { immichOnly = nil }
        }
        .sheet(isPresented: $showGen) {
            GenSheet(rows: selectedRows, pose: source.albumName ?? "", v3: source.v3) { msg in show(msg) }
        }
        .sheet(isPresented: Binding(get: { noteRows != nil }, set: { if !$0 { noteRows = nil } })) {
            NoteSheet(rows: noteRows ?? []) { msg in show(msg) }
        }
        .sheet(isPresented: Binding(get: { moveRows != nil }, set: { if !$0 { moveRows = nil } })) {
            MoveSheet(rows: moveRows ?? [], startVer: source.v5 == true ? "v5" : (source.v3 ? "v3" : "v4.5")) { msg in show(msg) }
        }
    }

    // MARK: HashPhotos-style selection bar: "N selected" on top, one icon pill at the bottom.
    // Tap a group = repeat its last choice; hold = its menu.

    private func last(_ group: String) -> String { UserDefaults.standard.string(forKey: "selLast_" + group) ?? "" }
    private func remember(_ group: String, _ v: String) { UserDefaults.standard.set(v, forKey: "selLast_" + group) }

    private var pillBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text("\(selected.count) selected").font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("batch-count")
                Spacer()
                Button { selected = model.loadedIndexes } label: { Image(systemName: "checkmark.circle") }
                    .accessibilityIdentifier("pill-selectall")
                Button { selecting = false } label: { Image(systemName: "xmark.circle") }
                    .accessibilityIdentifier("pill-exit")
            }
            .font(.title3)
            .padding(.horizontal, 16)
            HStack(spacing: 0) {
                // #93: which buttons sit on the bar (and in what order) is Settings > Order >
                // Selection pill buttons; the ones switched off are in More
                ForEach(OrderList.pillBar.visible, id: \.self) { id in pillItem(id) }
                Menu { moreMenu } label: { pillIcon("ellipsis", "more") }
                    .accessibilityIdentifier("pill-more")
            }
            .padding(.vertical, 8)
            .background(Color(white: 0.11), in: Capsule())
            .padding(.horizontal, 8)
        }
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("batch-bar")
        .task { await groups.load() }
        .sheet(isPresented: $showPresetPicker) {
            PresetPickerSheet { name in batchPreset(name) }
        }
        .sheet(isPresented: $showPosePicker) {
            PosePickerSheet(v3: source.v3, recent: RecentLabels.list, current: sheetCurrent ?? commonLabels,
                            onPick: { l in
                                remember("pose", "label:" + l)
                                batchLabel(l, "add")
                            },
                            onRemove: { l in batchLabel(l, "remove") })
        }
    }

    /// #93: one pill bar button by its Settings > Order id
    @ViewBuilder private func pillItem(_ id: String) -> some View {
        switch id {
        case "rate": group("rate", "star", rateMenu) { if let n = Int(last("rate")) { batchRate(n) } else { batchRate(5) } }
        case "fav": group("fav", "heart", favMenu) { batchFav(last("fav") != "off") }
        case "fix": group("fix", "wrench.adjustable", fixMenu) { repeatLabelish("fix") }
        case "pose":
            Button { openSheet(pose: true) } label: { pillIcon("figure.stand", "pose") }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pill-pose")
        case "body": group("body", "person.fill", bodyMenu) { repeatLabelish("body") }
        case "gen": group("gen", "wand.and.stars", genMenu) { repeatGen() }
        case "labels": labelsPill
        case "clip":
            Button { batchPcClip() } label: { pillIcon("doc.on.clipboard", "clip") }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pill-clip")
        case "viewSelected": pillButton(id, "rectangle.stack", "view") { viewSelectedAction() }
        case "slideshow": pillButton(id, "play.rectangle", "play") { playSelected() }
        case "saveSlides": pillButton(id, "rectangle.stack.badge.plus", "slides") { saveSlidesAction() }
        case "copy":
            Menu { copyMenu } label: { pillIcon("doc.on.doc", "copy") }
                .accessibilityIdentifier("pill-copy")
        case "queueJob": pillButton(id, "tray.and.arrow.down", "queue") { queueSelected() }
        case "immich": pillButton(id, "photo.on.rectangle.angled", "immich") { showAlbumPicker = true }
        case "save": pillButton(id, "square.and.arrow.down", "save") { batch("Save") { r in try await PhotoSaver.save(path: r.p) } }
        case "note": pillButton(id, "note.text", "note") { openNote() }
        case "move": pillButton(id, "folder", "move") { openMove() }
        case "pin": pillButton(id, selectionPinned ? "pin.slash" : "pin", "pin") { pinSelection() }
        default: EmptyView()
        }
    }

    private func pillButton(_ id: String, _ symbol: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button { act() } label: { pillIcon(symbol, title) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pill-" + id)
    }

    /// tap = the full label sheet; hold = the last 10 labels (like the viewer's + Label)
    private var labelsPill: some View {
        Menu {
            let have = source.kind == .xalbum ? Set<String>() : commonLabels
            let pins = LabelHistory.pins
            // the 5 most recent single labels, then the 5 most recent combos, then pinned combos
            let singles = LabelHistory.rows(combos: false).map { $0.labels[0] }
                .filter { !pins.contains([$0]) }.prefix(5)
            ForEach(Array(singles), id: \.self) { l in
                Button {
                    batchLabel(l, have.contains(l) ? "remove" : "add")
                } label: {
                    if have.contains(l) { Label(l, systemImage: "checkmark") } else { Text(l) }
                }
            }
            let recentCombos = LabelHistory.rows(combos: true).map { $0.labels }.filter { !pins.contains($0) }.prefix(5)
            if !recentCombos.isEmpty {
                Section("Recent combos") {
                    ForEach(Array(recentCombos), id: \.self) { ls in
                        Button { batchLabel(ls, "add", batch: UUID().uuidString) } label: {
                            Label(ls.joined(separator: " + "), systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
            }
            // #84: pinned combos (label sheet Recent > Pinned); tap = add the whole combo
            if !pins.isEmpty {
                Section("Pinned combos") {
                    ForEach(pins, id: \.self) { ls in
                        Button { batchLabel(ls, "add", batch: UUID().uuidString) } label: {
                            Label(ls.joined(separator: " + "), systemImage: "pin")
                        }
                    }
                }
            }
            Menu("More label actions") { labelsMenu }
        } label: { pillIcon("tag", "labels") } primaryAction: { openSheet(pose: false) }
            .accessibilityIdentifier("pill-labels")
    }

    private func pillIcon(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
            Text(title).font(.system(size: 9, weight: .medium))
        }
        .frame(maxWidth: .infinity)
        .foregroundColor(.white)
        .contentShape(Rectangle())
    }

    private func group<M: View>(_ id: String, _ symbol: String, _ menu: M, tap: @escaping () -> Void) -> some View {
        Menu { menu } label: { pillIcon(symbol, id) } primaryAction: { tap() }
            .accessibilityIdentifier("pill-" + id)
    }

    /// fix / pose / body remember "qt:<key>" or "label:<name>"; tap repeats it on the selection.
    private func repeatLabelish(_ g: String) {
        let v = last(g)
        if v.hasPrefix("qt:") { batchQuickTag(String(v.dropFirst(3))) }
        else if v.hasPrefix("label:"), LabelCatalog.shared.names.isEmpty || LabelCatalog.shared.names.contains(String(v.dropFirst(6))) {
            batchLabel(String(v.dropFirst(6)), "add")
        }
        else { show("Hold \(g) to pick one first") }
    }

    private func labelButton(_ g: String, _ l: String) -> some View {
        Button(l) { remember(g, "label:" + l); batchLabel(l, "add") }
    }

    @ViewBuilder private var rateMenu: some View {
        ForEach([5, 4, 3, 2, 1], id: \.self) { n in
            Button(String(repeating: "★", count: n)) { remember("rate", String(n)); batchRate(n) }
        }
        Button("Clear rating") { remember("rate", "0"); batchRate(0) }
    }

    @ViewBuilder private var favMenu: some View {
        Button("Favorite") { remember("fav", "on"); batchFav(true) }
        Button("Unfavorite") { remember("fav", "off"); batchFav(false) }
    }

    @ViewBuilder private var fixMenu: some View {
        // #106: order and visibility from Settings > Order > Fix menu (same items as before by default)
        let ids = MenuOrder.fix.visible(MenuOrder.defaults(.fix))
        ForEach(ids.filter { $0.hasPrefix("qt:") }, id: \.self) { id in
            let k = String(id.dropFirst(3))
            Button(QuickTags.all.first { $0.key == k }?.title ?? k) { remember("fix", id); batchQuickTag(k) }
        }
        Divider()
        ForEach(ids.filter { !$0.hasPrefix("qt:") }, id: \.self) { id in labelButton("fix", String(id.dropFirst(6))) }
    }

    @ViewBuilder private var poseMenu: some View {
        let recent = RecentLabels.list
        if !recent.isEmpty {
            Section("Recent") { ForEach(recent, id: \.self) { l in labelButton("pose", l) } }
        }
        Button("Search all labels...") { openSheet(pose: false) }
        Section("Pose") {
            ForEach(groups.tabs.first { $0.0 == "Pose" }?.1 ?? [], id: \.self) { l in labelButton("pose", l) }
        }
    }

    @ViewBuilder private var bodyMenu: some View {
        // real DOpus Body labels from /labels sections, never a made-up list (#74 item 15)
        // #106: order and visibility from Settings > Order > Body menu
        ForEach(MenuOrder.body.visible(MenuOrder.defaults(.body)), id: \.self) { id in
            labelButton("body", String(id.dropFirst(6)))
        }
    }

    private func repeatGen() {
        switch last("gen") {
        case "actual": batchGen(.actual)
        case "i2i": batchGen(.i2i)
        case "preset": showPresetPicker = true
        default: batchGen(.regen)
        }
    }

    @ViewBuilder private var genMenu: some View {
        Button("Regen") { remember("gen", "regen"); batchGen(.regen) }
        if !source.v3 { Button("Regen actual") { remember("gen", "actual"); batchGen(.actual) } }
        Button("i2i " + String(format: "%.2f", GenDefaults.i2iStrength)) { remember("gen", "i2i"); batchGen(.i2i) }
        // #90: the last Generate sheet options, in one tap (always listed; says so when none saved yet)
        if let last = GenOptions.last(v3: source.v3) {
            Button { batchGenOpts(last) } label: { Label("Use last settings: " + last.summary, systemImage: "clock.arrow.circlepath") }
        } else {
            Button("Use last settings (none yet: Start one from Generate with options)") { show("No last settings yet") }
        }
        Button("Use Discord preset...") { remember("gen", "preset"); showPresetPicker = true }
        Button("Generate with options...") { if selected.isEmpty { show("Nothing selected") } else { showGen = true } }
    }

    @ViewBuilder private var labelsMenu: some View {
        if let u = undo.stack.last {
            Button {
                Task { @MainActor in show(await undo.undoLast()) }
            } label: {
                Label("Undo " + (u.op == "add" ? "label " : "unlabel ") + (u.labels.first ?? "")
                      + " (\(u.paths.count))", systemImage: "arrow.uturn.backward")
            }
        }
        Button("Add label...") { openSheet(pose: false) }
        Button("Remove label...") { showRemoveLabelPicker = true }
        Menu("Quick tag") {
            ForEach(QuickTags.all, id: \.key) { q in Button(q.title) { batchQuickTag(q.key) } }
        }
    }

    @ViewBuilder private var moreMenu: some View {
        // #93: the pill buttons switched off in Settings > Order > Selection pill buttons, in that order
        ForEach(OrderList.pillBar.offInOrder, id: \.self) { id in moreItem(id) }
        Button("Clear selection") { selected = [] }
    }

    @ViewBuilder private func moreItem(_ id: String) -> some View {
        switch id {
        case "rate": Menu("Rate") { rateMenu }
        case "fav": Menu("Fav") { favMenu }
        case "fix": Menu("Fix") { fixMenu }
        case "pose": Button("Pose...") { openSheet(pose: true) }
        case "body": Menu("Body") { bodyMenu }
        case "gen": Menu("Generate") { genMenu }
        case "labels": Button("Labels...") { openSheet(pose: false) }
        case "clip": Button("PC clip") { batchPcClip() }
        case "viewSelected":
            // #87: the viewer on just the selection (label, rate, quick tag, unselect there)
            Button { viewSelectedAction() } label: { Label("View selected (\(selected.count))", systemImage: "rectangle.stack") }
                .accessibilityIdentifier("pill-view-selected")
        case "slideshow": Button("Play as slideshow") { playSelected() }
        case "saveSlides": Button("Save as slideshow...") { saveSlidesAction() }
        case "copy": Menu("Copy") { copyMenu }
        case "queueJob": Button("Queue for job") { queueSelected() }
        case "immich": Button("Immich album...") { showAlbumPicker = true }
        case "save": Button("Save to Photos") { batch("Save") { r in try await PhotoSaver.save(path: r.p) } }
        case "note": Button { openNote() } label: { Label("Note...", systemImage: "note.text") }
            .accessibilityIdentifier("pill-note")
        case "move": Button { openMove() } label: { Label("Move on PC...", systemImage: "folder") }
            .accessibilityIdentifier("pill-move")
        case "pin":
            if source.pinView != nil {
                Button { pinSelection() } label: {
                    Label(selectionPinned ? "Unpin" : "Pin to top", systemImage: selectionPinned ? "pin.slash" : "pin")
                }
                .accessibilityIdentifier("pill-pin")
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private var copyMenu: some View {
        Button("Copy filenames") { copyJoined { $0.n } }
        Button("Copy paths") { copyJoined { $0.p } }
        Button("Copy hashes") { copyJoined { $0.h ?? "" } }
    }

    private func viewSelectedAction() {
        if let i = selected.min() { gridMenuAction("viewSelected", i) } else { show("Nothing selected") }
    }

    private func playSelected() {
        let rs = selectedRows
        if rs.isEmpty { show("Nothing selected") } else { slidePlay = SlidePlay(rows: rs, v3: source.v3) }
    }

    private func saveSlidesAction() {
        if selected.isEmpty { show("Nothing selected"); return }
        let extra = source.kind != .global ? source.filter.summary : ""
        slideName = (source.title + (extra.isEmpty ? "" : " " + extra)).replacingOccurrences(of: ":", with: "")
        showSaveSlides = true
    }

    private func queueSelected() {
        let n = JobQueue.shared.add(rows: selectedRows, v3: source.v3, v5: source.v5 == true)
        show("Queued \(n) for a job (\(JobQueue.shared.paths.count) total)")
    }

    /// Use Discord preset: the whole selection in one /regen_phone_batch call (paths, no image upload).
    private func batchPreset(_ name: String) {
        let paths = selectedRows.map { $0.p }
        guard !paths.isEmpty else { show("Nothing selected"); return }
        Task { @MainActor in show(await GenService.sendPresetBatch(paths: paths, preset: name)) }
    }

    // MARK: batch bar (button order comes from Settings > Order)

    private var batchBar: some View {
        VStack(spacing: 6) {
            Text("\(selected.count) selected").font(.footnote.weight(.semibold))
                .accessibilityIdentifier("batch-count")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(OrderList.batchActions.visible, id: \.self) { id in batchItem(id) }
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("batch-bar")
    }

    @ViewBuilder
    private func batchItem(_ id: String) -> some View {
        switch id {
        case "selectAll": chip("Select all", "checkmark.circle") { selected = model.loadedIndexes }
        case "clear": chip("Clear", "xmark.circle") { selected = [] }
        case "copy":
            Menu {
                Button("Copy filenames") { copyJoined { $0.n } }
                Button("Copy paths") { copyJoined { $0.p } }
                Button("Copy hashes") { copyJoined { $0.h ?? "" } }
            } label: { chipLabel("Copy", "doc.on.doc") }
                .accessibilityIdentifier("batch-Copy")
        case "fav": chip("Fav", "heart") { batchFav(true) }
        case "rate":
            Menu {
                ForEach([5, 4, 3, 2, 1], id: \.self) { n in
                    Button(String(repeating: "★", count: n)) { batchRate(n) }
                }
                Button("Clear rating") { batchRate(0) }
            } label: { chipLabel("Rate", "star") }
                .accessibilityIdentifier("batch-Rate")
        case "quickTag":
            Menu {
                ForEach(QuickTags.all, id: \.key) { q in Button(q.title) { batchQuickTag(q.key) } }
            } label: { chipLabel("Quick tag", "tag") }
                .accessibilityIdentifier("batch-QuickTag")
        case "label": chip("Label...", "tag.circle") { openSheet(pose: false) }
        case "removeLabel": chip("Remove label...", "tag.slash") { showRemoveLabelPicker = true }
        case "gen":
            Menu {
                Button("Regen") { batchGen(.regen) }
                if !source.v3 { Button("Regen actual") { batchGen(.actual) } }
                Button("i2i " + String(format: "%.2f", GenDefaults.i2iStrength)) { batchGen(.i2i) }
                if let last = GenOptions.last, GenOptions.Preset.available(v3: source.v3).contains(last.preset) {
                    Button("Again: " + last.summary) { batchGenOpts(last) }
                }
                Button("Generate with options...") { if selected.isEmpty { show("Nothing selected") } else { showGen = true } }
            } label: { chipLabel("Generate", "wand.and.stars") }
                .accessibilityIdentifier("batch-Generate")
        case "queueJob": chip("Queue for job", "tray.and.arrow.down") {
            let n = JobQueue.shared.add(rows: selectedRows, v3: source.v3, v5: source.v5 == true)
            show("Queued \(n) for a job (\(JobQueue.shared.paths.count) total)")
        }
        case "immich": chip("Immich...", "photo.on.rectangle.angled") { showAlbumPicker = true }
        case "pcClip": chip("PC clip", "desktopcomputer") { batchPcClip() }
        case "save": chip("Save", "square.and.arrow.down") { batch("Save") { r in try await PhotoSaver.save(path: r.p) } }
        case "done": chip("Done", "checkmark") { selecting = false }
        default: EmptyView()
        }
    }

    private func chipLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
            Text(title)
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.white.opacity(0.12), in: Capsule())
    }

    private func chip(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { chipLabel(title, symbol) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("batch-" + title)
    }

    // MARK: actions

    /// Grid long press entries that act on one image: run the selection action on just that image.
    /// #87 "View selected": the viewer on just the selected images. Labels, stars and quick tags work
    /// as usual; unselecting there takes the image out of the grid selection.
    @ViewBuilder
    private func selectedViewer(_ o: Opened, _ only: [Int]) -> some View {
        // #93: the viewer keeps the rows it opened with; a row still in the grid is taken fresh from
        // there (new labels / stars), one that left the grid stays as it was. Selection maps by path.
        let pos = Dictionary(model.rows.enumerated().map { ($1.p, $0) }, uniquingKeysWith: { a, _ in a })
        let vrows = o.onlyRows.map { r in pos[r.p].map { model.rows[$0] } ?? r }
        let ok = o.onlyRows.map { pos[$0.p] ?? -1 }        // grid index per viewer row, -1 = left the grid
        ViewerRepresentable(rows: vrows, start: o.onlyRows.firstIndex { $0.p == (o.index < model.rows.count ? model.rows[o.index].p : "") } ?? 0, isV3: source.v3,
                            allLabels: source.kind == .xalbum, autoplay: false,
                            session: o.token,
                            pose: source.albumName ?? "",
                            selected: Set(ok.indices.filter { ok[$0] >= 0 && selected.contains(ok[$0]) }),
                            onSelectionChanged: { s in
                                let inGrid = Set(ok.filter { $0 >= 0 })
                                selected = Set(s.compactMap { $0 < ok.count && ok[$0] >= 0 ? ok[$0] : nil })
                                    .union(selected.subtracting(inGrid))
                            },
                            onFilter: { f in
                                opened = nil
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onViewerFilter(f) }
                            },
                            onClose: { opened = nil },
                            onNearEnd: {},
                            moreAfter: false,
                            onCloseAt: { k in
                                if k < vrows.count { revealPath = vrows[k].p; revealToken += 1 }
                            })
            .ignoresSafeArea()
            .background(ClearCoverBackground())
    }

    /// #90: a group header's Select: every image of the group joins the selection, and the pages not
    /// loaded yet are fetched so every batch action gets the whole group
    private func selectGroup(_ r: Range<Int>) {
        guard !r.isEmpty else { return }
        let idx = Set(r)
        selecting = true
        selected.formUnion(idx)
        show("Selected \(r.count) in this group")
        Task { @MainActor in await model.fill(idx) }
    }

    /// #106: pin / unpin images at the top of this view (saved on the PC by hash or file id), then reload it.
    private func setPins(_ rs: [Row], on: Bool) {
        guard let view = source.pinView else { show("This view cannot pin images"); return }
        guard !rs.isEmpty else { show("Nothing selected"); return }
        let items = rs.map { ["p": $0.p, "h": $0.h ?? ""] }
        let src = source
        Task { @MainActor in
            do {
                try await API.postJSON("/grid_pins", ["view": view, "on": on, "items": items])
                selected = []           // the rows move, so the picked positions would point at other images
                show(on ? "Pinned \(rs.count) to the top" : "Unpinned \(rs.count)")
                model.reload(fetch: { page in try await gridFetch(src, page) }, paths: { try await fetchPaths(src) },
                             snapKey: PathSnapshots.key(src))
            } catch {
                show("Pin failed: " + error.localizedDescription)
            }
        }
    }

    /// Selection: everything already pinned = unpin, else pin.
    private var selectionPinned: Bool { let rs = selectedRows; return !rs.isEmpty && rs.allSatisfy { $0.pin } }

    private func pinSelection() {
        let want = selected
        Task { @MainActor in
            await model.fill(want)
            let rs = want.sorted().compactMap { $0 < model.rows.count && !model.rows[$0].isBlank ? model.rows[$0] : nil }
            setPins(rs, on: !rs.allSatisfy { $0.pin })
        }
    }

    private func gridMenuAction(_ id: String, _ i: Int) {
        if id == "viewSelected" {          // before the guard: the tapped row may not be fetched yet
            let want = selected
            Task { @MainActor in
                await model.fill(want)          // sparse grid: rows of selected tiles not fetched yet
                let only = want.sorted().filter { $0 < model.rows.count && !model.rows[$0].isBlank }
                guard !only.isEmpty else { show("Nothing selected"); return }
                API.v5 = source.v5 == true
                opened = Opened(index: only.contains(i) ? i : only[0], only: only,
                                onlyRows: only.map { model.rows[$0] })
            }
            return
        }
        guard i < model.rows.count, !model.rows[i].isBlank else { return }
        if id == "slideshow" {
            slidePlay = SlidePlay(rows: Array(model.rows[i...].prefix(while: { !$0.isBlank })), v3: source.v3)
            return
        }
        if id == "pin" { setPins([model.rows[i]], on: !model.rows[i].pin); return }
        let keep = selected
        selected = [i]
        if id.hasPrefix("label:") || id.hasPrefix("unlabel:") {
            // #84 long-press label (Settings > Grid > Long press labels)
            let add = id.hasPrefix("label:")
            batchLabel(String(id.dropFirst(add ? 6 : 8)), add ? "add" : "remove")
            selected = keep
            return
        }
        switch id {
        case "fav": batchFav(!RatingsStore.shared.isFav(model.rows[i].p, v3: source.v3))
        case "rate5": batchRate(5)
        case "regen": batchGen(.regen)
        case "i2i": batchGen(.i2i)
        case "pcClip": batchPcClip()
        case "copyImage": copyImageToPhone(model.rows[i])
        case "queueJob", "queueLater":
            let n = JobQueue.shared.add(rows: [model.rows[i]], v3: source.v3, v5: source.v5 == true)
            show(n > 0 ? "Queued for later (\(JobQueue.shared.paths.count))" : "Already queued")
        case "save": batch("Save") { r in try await PhotoSaver.save(path: r.p) }
        case "immich":
            immichOnly = [model.rows[i].p]
            showAlbumPicker = true
        case "gen", "addLabel":
            // these open a sheet that reads the selection, so the one image stays selected
            if id == "gen" { showGen = true } else { openSheet(pose: false) }
            return
        default: break
        }
        selected = keep
    }

    /// Search across albums: how many images the ON "hide everywhere" presets removed from this result.
    private var hiddenNote: String {
        let n = hiddenCounts.counts[source] ?? 0
        return n > 0 ? " · \(n.formatted()) hidden" : ""
    }

    private var selectedRows: [Row] {
        selected.sorted().compactMap { $0 < model.rows.count && !model.rows[$0].isBlank ? model.rows[$0] : nil }
    }

    /// Remove the just-labeled images from this untagged / unlabeled view.
    private func flushRemovals() {
        guard !pendingRemoval.isEmpty else { return }
        let n = model.rows.filter { pendingRemoval.contains($0.p) }.count
        if n > 0 {
            selected = []                 // indexes shift when rows are removed
            // views that drop these on the server too (Unlabeled, untagged, unrated) vs a normal album
            model.remove(paths: pendingRemoval, serverKeeps: !(source.hidesLabeled || source.hidesRated))
            removedSinceBatch += n
            show("\(n) labeled, removed from this view")
        }
        pendingRemoval = []
    }

    private func show(_ t: String) {
        ClientLog.logIfError(t, where: "grid")
        toast = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { if toast == t { toast = nil } }
    }

    private func toggleFav(_ i: Int) {
        guard i < model.rows.count, !model.rows[i].isBlank else { return }
        let r = model.rows[i]
        let v3 = source.v3
        let now = !ratings.isFav(r.p, v3: v3)
        ratings.setFav(r.p, v3: v3, on: now)
        Task { @MainActor in
            do { try await API.postJSON("/fav", ["kind": v3 ? "images_v3" : "images", "key": r.p, "on": now]) }
            catch { ratings.setFav(r.p, v3: v3, on: !now); show("Fav failed: " + error.localizedDescription) }
        }
    }

    private func copyJoined(_ f: (Row) -> String) {
        let rs = selectedRows
        guard !rs.isEmpty else { show("Nothing selected"); return }
        Clip.copy(rs.map(f).filter { !$0.isEmpty }.joined(separator: "\n"))
        show("Copied \(rs.count)")
    }

    /// `after` gets the rows that worked, once, when the whole run is over (one notification for all of
    /// them, not one row removal and grid reload per image).
    private func batch(_ title: String, clearAfter: Bool = false, after: (([Row]) -> Void)? = nil,
                       _ op: @escaping (Row) async throws -> Void) {
        let rs = selectedRows
        guard !rs.isEmpty else { show("Nothing selected"); return }
        Task { @MainActor in
            var failed = 0
            var lastErr = ""
            var ok: [Row] = []
            var shownAt = Date.distantPast
            removedSinceBatch = 0
            for (i, r) in rs.enumerated() {
                // progress text a few times a second, not a screen update per image
                if Date().timeIntervalSince(shownAt) > 0.4 {
                    show("\(title) \(i + 1)/\(rs.count)")
                    shownAt = Date()
                }
                do { try await op(r); ok.append(r) } catch { failed += 1; lastErr = error.localizedDescription }
            }
            after?(ok)
            // let the "labeled" notifications land first, so the summary can say what left the view
            try? await Task.sleep(nanoseconds: 150_000_000)
            flushRemovals()
            var msg = failed == 0 ? "\(title): \(rs.count) done" : "\(title): \(rs.count - failed) done, \(failed) failed (\(lastErr))"
            if removedSinceBatch > 0 { msg += ", \(removedSinceBatch) removed from this view" }
            show(msg)
            if clearAfter && failed == 0 && Prefs.clearSelAfterLabel { selected = [] }
        }
    }

    private func batchFav(_ on: Bool) {
        let v3 = source.v3
        batch("Fav") { r in
            try await API.postJSON("/fav", ["kind": v3 ? "images_v3" : "images", "key": r.p, "on": on])
            await MainActor.run { RatingsStore.shared.setFav(r.p, v3: v3, on: on) }
        }
    }

    private func batchRate(_ n: Int) {
        batch(n == 0 ? "Clear rating" : "Rate \(n)", after: { ok in
            if n > 0 && !ok.isEmpty {
                NotificationCenter.default.post(name: .imagesRated, object: nil, userInfo: ["paths": ok.map { $0.p }])
            }
        }) { r in
            try await API.postJSON("/rate", ["path": r.p, "value": n])
            await MainActor.run { RatingsStore.shared.setStar(r.p, n) }
        }
    }

    private func batchQuickTag(_ key: String) {
        let v3 = source.v3
        batch("Tag " + key, clearAfter: true) { r in
            try await API.postJSON("/quicktag_append", ["path": r.p, "list": key, "v3": v3])
        }
    }

    /// Labels every selected image already has (the grouped label sheet shows these as on).
    /// label -> how many selected images have it (Swap pose lists labels on any of them)
    private var labelCounts: [String: Int] {
        var c: [String: Int] = [:]
        for r in selectedRows { for l in Set(r.labels) { c[l, default: 0] += 1 } }
        return c
    }

    private var commonLabels: Set<String> {
        let rs = selectedRows
        guard let first = rs.first else { return [] }
        return rs.dropFirst().reduce(Set(first.labels)) { $0.intersection($1.labels) }
    }

    /// Opens the label / pose sheet. Unlabeled albums: the rows' labels are WD pose guesses, not DOpus
    /// labels, so the check marks come from the real labels (/imglabels_batch) instead.
    private func openSheet(pose: Bool) {
        let present = { if pose { showPosePicker = true } else { showLabelPicker = true } }
        guard source.kind == .xalbum else { sheetCurrent = nil; sheetHave = nil; present(); return }
        let paths = selectedRows.map { $0.p }
        Task { @MainActor in
            var common: Set<String>? = nil
            var have: [String: Int] = [:]
            if let d = try? await API.postJSON("/imglabels_batch", ["paths": paths], timeout: 30),
               let m = d["labels"] as? [String: [String]] {
                for p in paths {
                    let s = Set(m[p] ?? [])
                    common = common.map { $0.intersection(s) } ?? s
                    for l in s { have[l, default: 0] += 1 }
                }
            }
            sheetCurrent = common ?? []
            sheetHave = have
            present()
        }
    }

    private func batchLabel(_ label: String, _ op: String) { batchLabel([label], op) }

    /// Label sheet Undo: undo the last label action, put those images back in this view (Hide after
    /// labeling took them out) and select them.
    private func undoAndReselect() {
        Task { @MainActor in
            let (msg, ops) = await undo.undoAction()
            guard !ops.isEmpty else { show(msg); return }
            let paths = Set(ops.flatMap { $0.paths })
            pendingRemoval.subtract(paths)
            model.restore(paths: paths)
            for o in ops { model.updateLabels(paths: Set(o.paths), labels: o.labels, add: o.op != "add") }
            let idx = Set(model.rows.indices.filter { !model.rows[$0].isBlank && paths.contains(model.rows[$0].p) })
            if !idx.isEmpty {
                selecting = true
                selected = idx
                if let first = idx.min() { revealPath = model.rows[first].p; revealToken += 1 }
            }
            show(msg + (idx.isEmpty ? "" : ", \(idx.count) selected"))
        }
    }

    private func batchLabel(_ labels: [String], _ op: String, batch: String? = nil) {
        let real = op == "add" && labels.contains { !LabelCatalog.shared.isMeta($0) }
        guard !selected.isEmpty, !labels.isEmpty else { show("Nothing selected"); return }
        if op == "add" { RecentLabels.push(labels) }
        let title = (op == "add" ? "Label " : "Unlabel ") + labels.joined(separator: ", ")
        let want = selected
        Task { @MainActor in
            await model.fill(want)
            // #84: the images picked when this was tapped (grid long press restores the old
            // selection right after the call, so reading `selected` here found nothing)
            let paths = want.sorted().compactMap { i in
                i < model.rows.count && !model.rows[i].isBlank ? model.rows[i].p : nil
            }
            guard !paths.isEmpty else { show("Nothing selected"); return }
            show(title + ": \(paths.count)...")
            var done: [String] = []
            var failed: [String] = []
            var queued = 0                  // of the failed ones: really waiting in the retry queue
            var changed: [String: [String]] = [:]   // label -> paths where it really flipped (undo touches only these)
            var reasons: [String: Int] = [:]        // why the server refused some images -> how many
            var i = 0
            while i < paths.count {
                let chunk = Array(paths[i..<min(i + 100, paths.count)])
                do {
                    // ok:false only means SOME images were refused: read the per-image results, never drop the chunk
                    let d = try await API.postJSONLoose("/label_batch", ["paths": chunk, "labels": labels, "op": op], timeout: 180)
                    let res = (d["results"] as? [String: Any]) ?? [:]
                    let why = (d["reasons"] as? [String: String]) ?? [:]
                    for p in chunk {
                        if (res[p] as? Bool) ?? true { done.append(p) } else {
                            failed.append(p)
                            let w = (why[p] ?? "refused").replacingOccurrences(of: #" \(\d+ chars\)"#, with: "", options: .regularExpression)
                            reasons[w, default: 0] += 1
                        }
                    }
                    for pair in (d["changes"] as? [[String]]) ?? [] where pair.count == 2 { changed[pair[1], default: []].append(pair[0]) }
                } catch {
                    LabelRetry.shared.enqueue(paths: chunk, labels: labels, op: op, error: error)
                    failed += chunk
                    if !LabelRetry.isPermanent(error) { queued += chunk.count }
                }
                i += 100
            }
            let b = batch ?? (labels.count > 1 ? UUID().uuidString : nil)
            for (l, ps) in changed { LabelUndo.shared.record(paths: ps, labels: [l], op: op, batch: b) }
            // grid captions follow the change at once (#81)
            model.updateLabels(paths: Set(done), labels: labels, add: op == "add")
            removedSinceBatch = 0
            if op == "add" && !done.isEmpty {
                NotificationCenter.default.post(name: .imagesLabeled, object: nil, userInfo: ["paths": done, "real": real, "adds": labels])
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            flushRemovals()
            // only whole-request failures are queued; images the server refused are not retried, so say so
            var msg = "\(title): \(done.count) done"
            if queued > 0 { msg += ", \(queued) queued to retry" }
            if failed.count > queued {
                let why = reasons.map { "\($0.value) \($0.key)" }.sorted().joined(separator: ", ")
                msg += ", \(failed.count - queued) skipped" + (why.isEmpty ? "" : " (\(why))")
            }
            if removedSinceBatch > 0 { msg += ", \(removedSinceBatch) removed from this view" }
            show(msg)
            // the selection goes once the change is done; only images waiting to retry keep it
            if queued == 0 && !done.isEmpty && Prefs.clearSelAfterLabel { selected = [] }
        }
    }

    private func batchGen(_ preset: GenOptions.Preset) {
        var o = GenOptions()
        o.preset = preset
        batchGenOpts(o)
    }

    /// Gen on the selection with these options; selected rows not fetched yet (#90 group Select) load first.
    private func batchGenOpts(_ o: GenOptions) {
        guard !selected.isEmpty else { show("Nothing selected"); return }
        let want = selected
        let pose = source.albumName ?? ""
        Task { @MainActor in
            await model.fill(want)
            let rs = want.sorted().compactMap { i in i < model.rows.count && !model.rows[i].isBlank ? model.rows[i] : nil }
            guard !rs.isEmpty else { show("Nothing selected"); return }
            show("\(o.preset.title): sending \(rs.count)...")
            show(await GenService.send(rows: rs, pose: pose, opts: o))
        }
    }

    private func batchImmich(_ albums: [String], paths only: [String]? = nil) {
        let paths = only ?? selectedRows.map { $0.p }
        guard !paths.isEmpty, !albums.isEmpty else { show("Nothing selected"); return }
        show("Immich: sending \(paths.count)...")
        Task { @MainActor in
            do {
                // 25 per request, like the web gallery
                var i = 0
                while i < paths.count {
                    let slice = Array(paths[i..<min(i + 25, paths.count)])
                    try await API.postJSON("/immich_add_paths", ["paths": slice, "albums": albums], timeout: 180)
                    i += 25
                }
                show("Immich: \(paths.count) added to \(albums.joined(separator: ", "))")
            } catch {
                show("Immich failed: " + error.localizedDescription)
            }
        }
    }

    /// Grid long press "Copy image": the phone clipboard gets the original file (keeps the NAI
    /// metadata), else the cached thumbnail. Same as the viewer's Copy image.
    private func copyImageToPhone(_ r: Row) {
        show("Copying...")
        Task { @MainActor in
            var data: Data? = nil
            if let u = API.urlItems("/img", [("p", r.p), ("dl", "1")]) {
                data = (try? await URLSession.shared.data(from: u))?.0
            }
            if let d = data, !d.isEmpty {
                let low = r.p.lowercased()
                let type = low.hasSuffix(".png") ? "public.png" : (low.hasSuffix(".webp") ? "org.webmproject.webp" : "public.jpeg")
                UIPasteboard.general.setData(d, forPasteboardType: type)
                show("Image copied")
            } else if let img = ImageLoader.shared.cachedThumb(r.p) {
                UIPasteboard.general.image = img
                show("Copied the thumbnail (full image did not load)")
            } else {
                show("Copy failed: image did not load")
            }
        }
    }

    /// #106: every selected row, pages not loaded yet fetched first (like PC clip)
    private func filledSelection() async -> [Row] {
        let want = selected
        await model.fill(want)
        return want.sorted().compactMap { i in i < model.rows.count && !model.rows[i].isBlank ? model.rows[i] : nil }
    }

    private func openNote() {
        Task { @MainActor in
            let rs = await filledSelection()
            if rs.isEmpty { show("Nothing selected") } else { noteRows = rs }
        }
    }

    private func openMove() {
        Task { @MainActor in
            let rs = await filledSelection()
            if rs.isEmpty { show("Nothing selected") } else { moveRows = rs }
        }
    }

    private func batchPcClip() {
        guard !selected.isEmpty else { show("Nothing selected"); return }
        let want = selected
        Task { @MainActor in
            await model.fill(want)
            // the images picked when this was tapped: a grid long press restores the old selection
            // right after the call, so reading `selected` here found nothing ("Nothing selected")
            let rows = want.sorted().compactMap { i in
                i < model.rows.count && !model.rows[i].isBlank ? model.rows[i] : nil
            }
            let paths = rows.map { $0.p }
            guard !paths.isEmpty else { show("Nothing selected"); return }
            // hashes let the server find the NAI gens file without reading each image (60 files were timing out)
            let hashes = rows.map { $0.h ?? "" }
            do {
                try await API.postJSON("/clip_paths_pc", ["paths": paths, "hashes": hashes, "paste": false], timeout: 120)
                show("PC clipboard: \(paths.count) files")
            } catch {
                show("PC clip failed: " + error.localizedDescription)
            }
        }
    }
}

// MARK: - Pickers used by the batch bar

struct LabelPickerSheet: View {
    let v3: Bool
    var title: String = "Add label"
    let onPick: (String) -> Void
    @ObservedObject private var catalog = LabelCatalog.shared
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
            LabelSearchBar(text: $query, prompt: "Filter labels")
            List {
                ForEach(catalog.names.filter { LabelMatch.matches($0, query) }, id: \.self) { n in
                    Button { onPick(n); dismiss() } label: {
                        HStack {
                            Image(systemName: catalog.isMeta(n) ? "tag.fill" : "tag")
                            Text(n)
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pick-label-" + n)
                }
            }
            .listStyle(.plain)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { await catalog.load(v3: v3) }
    }
}

/// Selection bar "pose" (#81): what the selection already has on top (tap = remove), recent pose
/// labels, then the Pose, Secondary pose and Framing groups of label_groups.txt. Every other label
/// shows only while searching. A list (not a menu), so scrolling never applies a label.
struct PosePickerSheet: View {
    let v3: Bool
    let recent: [String]
    let current: Set<String>
    let onPick: (String) -> Void
    let onRemove: (String) -> Void
    @ObservedObject private var catalog = LabelCatalog.shared
    @ObservedObject private var groups = LabelGroups.shared
    @State private var query = ""
    @State private var refreshing = false
    @Environment(\.dismiss) private var dismiss

    private static let groupNames = ["Pose", "Secondary pose", "Framing"]

    private func keep(_ n: String) -> Bool { LabelMatch.matches(n, query) }

    /// the three groups (subgroups as their own sections), in label_groups.txt order
    private var sections: [(String, [String])] {
        groups.fileOrder.filter { g in Self.groupNames.contains { g == $0 || g.hasPrefix($0 + " / ") } }
            .map { ($0, groups.fileGroups[$0] ?? []) }
    }

    private var poseSet: Set<String> { Set(sections.flatMap { $0.1 }.map { $0.lowercased() }) }

    private func row(_ n: String) -> some View {
        Button { onPick(n); dismiss() } label: {
            HStack { Text(n); Spacer() }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pick-pose-" + n)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
            LabelSearchBar(text: $query, prompt: "Filter labels")
            List {
                let have = current.sorted { (groups.chipRank($0) ?? 99_999, $0) < (groups.chipRank($1) ?? 99_999, $1) }
                if !have.isEmpty {
                    Section("On these images (tap to remove)") {
                        ForEach(have, id: \.self) { n in
                            Button { onRemove(n); dismiss() } label: {
                                HStack {
                                    Text(n)
                                    Spacer()
                                    Image(systemName: "minus.circle").foregroundColor(.red)
                                }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("pose-have-" + n)
                        }
                    }
                }
                let ps = poseSet
                let r = recent.filter { keep($0) && ps.contains($0.lowercased()) }
                if !r.isEmpty { Section("Recent") { ForEach(r, id: \.self) { row($0) } } }
                ForEach(sections, id: \.0) { s in
                    let list = s.1.filter(keep)
                    if !list.isEmpty { Section(s.0) { ForEach(list, id: \.self) { row($0) } } }
                }
                if !query.isEmpty {
                    let other = catalog.names.filter { keep($0) && !ps.contains($0.lowercased()) }
                    if !other.isEmpty { Section("Other labels") { ForEach(other, id: \.self) { row($0) } } }
                }
                if sections.isEmpty {
                    Text(refreshing ? "Loading..." : "No label groups yet: tap refresh")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            }
            .navigationTitle("Pose label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        refreshing = true
                        Task { @MainActor in
                            await groups.reload()
                            await catalog.load(v3: v3)
                            refreshing = false
                        }
                    } label: {
                        if refreshing { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .accessibilityIdentifier("pose-refresh")
                }
            }
        }
        .task {
            await groups.load()
            await catalog.load(v3: v3)
        }
    }
}

struct AlbumPickerSheet: View {
    let onPick: ([String]) -> Void
    @State private var albums: [String] = []
    @State private var query = ""
    @State private var newName = ""
    @State private var err: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("New album") {
                    HStack {
                        TextField("album name", text: $newName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        Button("Create + add") {
                            let t = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !t.isEmpty { onPick([t]); dismiss() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                Section("Immich albums") {
                    if let e = err { Text(e).font(.footnote).foregroundColor(.secondary) }
                    ForEach(albums.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { n in
                        Button { onPick([n]); dismiss() } label: {
                            HStack { Image(systemName: "rectangle.stack"); Text(n); Spacer() }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $query, prompt: "Filter albums")
            .navigationTitle("Add to Immich album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task {
            do {
                let any = try await API.getAny("/immich_albums_phone")
                if let d = any as? [String: Any], let a = d["all"] as? [String] {
                    albums = a.filter { !$0.hasPrefix("+") }
                }
            } catch { err = error.localizedDescription }
        }
    }
}


// MARK: - label sort headers

/// "poselabel" / "metalabel" when the sort is by tags, else nil.
func labelSortKey(_ sort: String) -> String? {
    let k = sort.split(separator: ":").first.map(String.init) ?? ""
    return k == "poselabel" || k == "metalabel" ? k : nil
}

/// Header views need the rows in order (no blank slots): id search without a sort and the label sorts.
func gridSparse(_ s: Source, _ sort: String) -> Bool {
    // #87: the grouped tags sort sends every group up front, so its headers need no rows: it loads by
    // position like a plain album (a jump to the 3rd group costs one page, not every page before it)
    if sort.hasPrefix("poselabel") && (s.kind == .album || s.kind == .xalbum) { return true }
    // #89: a grouped search gets every header and size with page 0, so it loads by position too
    if searchGrouped(s) { return true }
    return !((s.isIdSearch && sort.isEmpty) || labelSortKey(sort) != nil)
}

/// fetchPage, plus a header per label when sorted by tags: the row's first label of that kind
/// goes in `album`, which the grid uses for its section headers.
@MainActor
func gridFetch(_ s: Source, _ page: Int) async throws -> ([Row], Int) {
    var (rows, total) = try await fetchPage(s, page)
    // #89: a grouped search's headers are the server's groups (row.album), not the label sort's
    guard !searchGrouped(s), let key = labelSortKey(s.filter.sort) else { return (rows, total) }
    let cat = LabelCatalog.shared
    let lg = LabelGroups.shared
    await lg.loadFile()
    for i in rows.indices {
        // #84: pose sort headers use only Pose / Framing / Secondary pose labels
        let ls = rows[i].wd ? rows[i].labels
            : rows[i].labels.filter { key == "metalabel" ? cat.isMeta($0) : lg.isPose($0) }
        // pose sort: same groups as the DOpus Pose Group column (server sends them as `pg`)
        rows[i].album = rows[i].pin ? "Pinned" : ((key == "poselabel" ? rows[i].pg : nil) ?? ls.first ?? "No label")
    }
    return (rows, total)
}
