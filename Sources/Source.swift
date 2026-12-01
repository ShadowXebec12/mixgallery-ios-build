import Foundation

// MARK: - Filters (same parameters the web gallery sends)

struct FilterState: Hashable, Codable {
    var include: [String] = []   // label include (all must match, unless labelOr is on)
    var labelOr = false          // match ANY of the included labels instead of all of them
    var exclude: [String] = []   // label exclude
    var chars: [String] = []
    var series: [String] = []
    var styles: [String] = []
    var mixes: [String] = []
    var chunks: [String] = []
    var qt: [String] = []        // quick-tag lists the image must be in
    var qtExclude: [String] = [] // quick-tag lists the image must not be in
    var pids: [String] = []      // prompt ids (prefix picks the tier, like the web gallery)
    var nameq = ""               // filename contains (global search)
    var hashq = ""               // signed_hash contains (global search)
    var fav = false
    var untagged = false         // only images with no real (non-meta) label
    var dateFrom = ""
    var dateTo = ""
    var sort = ""
    /// Search tab AND / OR / NOT terms (JSON for /search expr=) and their readable text.
    /// Optional on purpose: old bookmarks / recents decode unchanged and encode the same.
    var expr: String? = nil
    var exprText: String? = nil
    /// Hide images that already have a Pose / Framing / Secondary pose label (server hideposed=1).
    /// Optional so saved bookmarks / recents still decode.
    var hidePosed: Bool? = nil
    /// #106 Hide images whose source file is in a Move folder (server hidemoved=1). Optional for old bookmarks.
    var hideMoved: Bool? = nil
    /// #89 Search tab: which images a search covers: "pose" (pose album images), "nopose" (images no
    /// pose album holds), nil = all. Sent only to /search and /searchfacets (scope=).
    var searchScope: String? = nil
    /// #89 Search tab: group the results by "pose" (album), "char" or "mix", nil = no groups.
    /// Sent only to /search (group=); the grid shows collapsible headers.
    var groupBy: String? = nil

    var activeCount: Int {
        include.count + exclude.count + chars.count + series.count + styles.count + mixes.count
            + chunks.count + qt.count + qtExclude.count + pids.count
            + (nameq.isEmpty ? 0 : 1) + (hashq.isEmpty ? 0 : 1)
            + (fav ? 1 : 0) + (untagged ? 1 : 0) + (hidePosed == true ? 1 : 0) + (hideMoved == true ? 1 : 0) + (dateFrom.isEmpty ? 0 : 1) + (dateTo.isEmpty ? 0 : 1)
    }

    var isActive: Bool { activeCount > 0 || !sort.isEmpty || expr != nil }

    func items() -> [(String, String)] {
        var o: [(String, String)] = []
        include.forEach { o.append(("label", $0)) }
        if labelOr && include.count > 1 { o.append(("label_mode", "or")) }
        exclude.forEach { o.append(("exclude", $0)) }
        chars.forEach { o.append(("char", $0)) }
        series.forEach { o.append(("series", $0)) }
        styles.forEach { o.append(("style", $0)) }
        mixes.forEach { o.append(("mix", $0)) }
        chunks.forEach { o.append(("chunk", $0)) }
        qt.forEach { o.append(("qt", $0)) }
        qtExclude.forEach { o.append(("qt_exclude", $0)) }
        pids.forEach { o.append(("pid", $0)) }
        if !nameq.isEmpty { o.append(("nameq", nameq)) }
        if !hashq.isEmpty { o.append(("hashq", hashq)) }
        if fav { o.append(("fav", "1")) }
        if untagged { o.append(("nolabel", "1")) }
        if hidePosed == true { o.append(("hideposed", "1")) }
        if hideMoved == true { o.append(("hidemoved", "1")) }
        if !dateFrom.isEmpty { o.append(("date_from", dateFrom)) }
        if !dateTo.isEmpty { o.append(("date_to", dateTo)) }
        if !sort.isEmpty { o.append(("sort", sort)) }
        // #87: tags sort = merged pose groups, biggest first, newest first inside (app only)
        if sort.hasPrefix("poselabel") { o.append(("pggroup", "count")) }
        return o
    }

    /// Short human summary for bookmarks and the title bar.
    var summary: String {
        var parts: [String] = []
        if let t = exprText, !t.isEmpty { parts.append(t) }
        if !nameq.isEmpty { parts.append("name: " + nameq) }
        if !hashq.isEmpty { parts.append("hash: " + hashq) }
        if !pids.isEmpty { parts.append("prompt " + pids.joined(separator: ",")) }
        if !include.isEmpty { parts.append("+" + include.joined(separator: " +")) }
        if !exclude.isEmpty { parts.append("-" + exclude.joined(separator: " -")) }
        if !chars.isEmpty { parts.append(chars.joined(separator: ", ")) }
        if !series.isEmpty { parts.append(series.joined(separator: ", ")) }
        if !mixes.isEmpty { parts.append("mix " + mixes.joined(separator: ",")) }
        if !chunks.isEmpty { parts.append(chunks.joined(separator: ", ")) }
        if !styles.isEmpty { parts.append(styles.joined(separator: ", ")) }
        if !qt.isEmpty { parts.append("qt " + qt.joined(separator: ",")) }
        if !qtExclude.isEmpty { parts.append("not " + qtExclude.joined(separator: ",")) }
        if fav { parts.append("favs") }
        if untagged { parts.append("untagged") }
        if hidePosed == true { parts.append("no pose labels") }
        if hideMoved == true { parts.append("not moved") }
        if !dateFrom.isEmpty || !dateTo.isEmpty { parts.append(dateFrom + ".." + dateTo) }
        if !sort.isEmpty { parts.append("sort " + sort) }
        return parts.joined(separator: " · ")
    }
}

/// The six fixed quick-tag lists (same keys as the server's QUICKTAG_FILES).
enum QuickTags {
    static let all: [(key: String, title: String)] = [
        ("bad", "Bad"), ("average", "Average"), ("no_name", "No name"),
        ("cref", "Cref"), ("i2i_only", "i2i only"), ("watermark", "Watermark"),
    ]
}

// MARK: - What the grid is showing

struct Source: Hashable, Codable {
    enum Kind: String, Hashable, Codable { case album, label, mix, query, global, paths, unlabeled, xalbum, posetag }

    var kind: Kind
    var name: String
    var pose: String? = nil      // label scoped to one album
    var v3 = false
    var v5: Bool? = nil          // V5 poses (v3 routes + ver=5); v3 is true too
    var col: String? = nil       // v4.5 routes + col=: "v4" = V4 albums, "v45c" = v4.5 curated (nil = v4.5)
    var filter = FilterState()
    var paths: [String] = []     // kind == .paths: an explicit list of images (mix samples, wiki tag samples)
    var rated: String? = nil     // kind == .xalbum: unrated | rated | 5 | all (pose = the pose tag filter)
    var tags: [String]? = nil    // kind == .posetag: the picked pose tags (filter.labelOr = match any)
    var scope: String? = nil     // kind == .posetag: v45 | v3 | v5 | all
    var poseBase: Bool? = nil    // kind == .posetag: drawer layout B (label_groups Pose labels, /pose_base_imgs)
    var sub: String? = nil       // kind == .posetag + poseBase: framing / secondary sub-row picked under the pose

    /// Same source with the sort cleared - used as the grid's SwiftUI identity so that changing
    /// the sort re-orders the loaded rows instead of rebuilding the screen from nothing.
    var identityIgnoringSort: Source {
        var c = self
        c.filter.sort = ""
        return c
    }

    var title: String {
        switch kind {
        case .album: return (v5 == true ? "V5 " : (v3 ? "V3 " : colPrefix)) + name
        case .label: return "# " + name + (pose.map { " in " + $0 } ?? "")
        case .mix: return "mix " + name
        case .query: return name
        case .global:
            let s = filter.summary
            return s.isEmpty ? (v5 == true ? "All V5 albums" : (v3 ? "All V3 albums" : "All \(colPrefix)albums")) : s
        case .paths: return name
        case .unlabeled: return "Unlabeled: " + name
        case .xalbum: return name
        case .posetag: return "Poses: " + name
        }
    }

    /// "V4 " / "4.5c " title prefix of the v4 and v4.5 curated albums
    var colPrefix: String { col == "v4" ? "V4 " : (col == "v45c" ? "4.5c " : "") }

    var albumName: String? {
        switch kind {
        case .album: return name
        case .label: return pose
        default: return nil
        }
    }

    /// #106: which view's pins this grid shows (album, pose label view, Unlabeled album); nil = cannot pin.
    /// Filters, sort and chips are not part of it: a pin stays whatever narrows the view.
    var pinView: String? {
        let ver = v5 == true ? "v5" : (v3 ? "v3" : (col ?? "v45"))
        switch kind {
        case .album: return "album|\(ver)|\(name)"
        case .label: return "label|\(ver)|\(pose ?? "")|\(name)"
        case .xalbum: return "xalbum|\(name)"
        case .posetag:
            let t = (tags ?? []).sorted().joined(separator: "+")
            return t.isEmpty ? nil : "pose|\(scope ?? "v45")|\(t)|\(sub ?? "")"
        default: return nil
        }
    }

    var supportsFilters: Bool { kind == .album || kind == .label || kind == .global }
    /// Every-album search for a prompt id, mix id or character (chips, Everywhere): shown with a pose
    /// album header above each album's images, sorted inside each album, like the web gallery.
    var isIdSearch: Bool {
        kind == .global && (!filter.pids.isEmpty || !filter.mixes.isEmpty || !filter.chars.isEmpty)
    }
    var supportsSort: Bool { supportsFilters || kind == .xalbum || kind == .posetag }   // #74 item 11
    /// Unlabeled album in "Unrated" mode: a rated image leaves the grid.
    var hidesRated: Bool { kind == .xalbum && (rated ?? "unrated") == "unrated" }

    /// Views where an image should leave the grid as soon as it gets a real label.
    var hidesLabeled: Bool { kind == .unlabeled || (supportsFilters && filter.untagged) }
}

private func oneShot(_ q: String, _ page: Int) async throws -> ([Row], Int) {
    if page > 0 { return ([], 0) }
    let r = try await API.get(RowsResponse.self, "/idsearch", ["q": q])
    return (r.rows, r.rows.count)
}

/// The filter plus the always-excluded labels from Settings. A label you are looking at on purpose
/// (the opened label, or one you included) is never excluded.
private func withPermaExclude(_ f: FilterState, keep: [String]) -> FilterState {
    var f = f
    let skip = Set(keep + f.include + f.exclude)
    f.exclude += Prefs.permaExclude.filter { !skip.contains($0) }
    return f
}

/// Per search view: images the ON "hide everywhere" presets left out (shown next to the count).
@MainActor
final class HiddenCounts: ObservableObject {
    static let shared = HiddenCounts()
    @Published private(set) var counts: [Source: Int] = [:]

    func set(_ s: Source, _ n: Int) {
        guard counts[s] != n else { return }
        if counts.count > 50 { counts = [:] }
        counts[s] = n
    }
}

func fetchPage(_ s: Source, _ page: Int) async throws -> ([Row], Int) {
    try await API.$colScope.withValue(s.v3 ? "" : (s.col ?? "")) {
        try await API.$v5Scope.withValue(s.v5 == true) { try await fetchPageScoped(s, page) }
    }
}

/// Route + query of the views whose server list is one plain filtered + sorted list (album, label,
/// Unlabeled group, Poses drawer, Unlabeled folder). Shared by the page fetch and `fetchPaths`.
private func listRequest(_ s: Source, _ page: Int) -> (String, [(String, String)])? {
    guard let (route, items) = plainListRequest(s, page) else { return nil }
    return (route, items + (s.pinView.map { [("pin", $0)] } ?? []))
}

private func plainListRequest(_ s: Source, _ page: Int) -> (String, [(String, String)])? {
    switch s.kind {
    case .album:
        var items: [(String, String)] = [("name", s.name), ("page", String(page)), ("per", "200")]
        items += withPermaExclude(s.filter, keep: []).items()
        return (s.v3 ? "/v3pose" : "/pose", items)
    case .label:
        var items: [(String, String)] = [("label", s.name), ("page", String(page)), ("per", "200")]
        if let p = s.pose { items.append(("pose", p)) }
        // the primary label is `label`; extra include labels are only meaningful when scoped to an album
        var f = s.filter
        if s.pose == nil { f.include = [] }
        items += withPermaExclude(f, keep: [s.name]).items()
        return ("/labelfilter", items)
    case .unlabeled:
        // classifier-grouped images that have no label yet (the server drops them once labeled)
        return ("/unlabeled", [("pose", s.name), ("page", String(page)), ("per", "200")])
    case .posetag:
        // Poses drawer: one combined pose tag per image across every album of the scope
        var items: [(String, String)] = [("scope", s.scope ?? "v45"), ("mode", s.filter.labelOr ? "any" : "all"),
                                         ("page", String(page)), ("per", "200")]
        (s.tags ?? []).forEach { items.append(("tag", $0)) }
        // chips tapped in the viewer narrow the drawer result (mix / character / prompt id)
        // Filters sheet in the drawer view (#74 item 1): only the keys /posetag_imgs reads
        let ptKeys: Set<String> = ["label", "exclude", "char", "mix", "pid", "fav", "qt", "qt_exclude"]
        items += withPermaExclude(s.filter, keep: s.tags ?? []).items().filter { ptKeys.contains($0.0) }
        if !s.filter.sort.isEmpty { items.append(("sort", s.filter.sort)) }
        if let sb = s.sub, !sb.isEmpty { items.append(("sub", sb)) }
        return (s.poseBase == true ? "/pose_base_imgs" : "/posetag_imgs", items)
    case .xalbum:
        // the web gallery's Unlabeled folders (api char gens / ditto v4.5 / ditto v5 ...)
        var items: [(String, String)] = [("name", s.name), ("rated", s.rated ?? "unrated"),
                                         ("page", String(page)), ("per", "200")]
        if let t = s.pose, !t.isEmpty { items.append(("tag", t)) }
        // chips, drawer (Match any = label_mode=or) and the Filters sheet: every filter key, sort included
        items += s.filter.items()
        return ("/xalbum", items)
    default:
        return nil
    }
}

/// #87: key of a view's grouped tags sort list in PoseGroupStore (its request without the page), nil when
/// the view has no such list.
func poseGroupKey(_ s: Source) -> String? {
    if searchGrouped(s) {
        // #89: the grouped search's header list (page 0 of /search carries every group and its size)
        return "/search?" + searchItems(s, 0).filter { $0.0 != "page" && $0.0 != "per" }.map { $0.0 + "=" + $0.1 }.joined(separator: "&")
    }
    guard s.filter.sort.hasPrefix("poselabel"), let (route, items) = listRequest(s, 0) else { return nil }
    return route + "?" + items.filter { $0.0 != "page" && $0.0 != "per" }.map { $0.0 + "=" + $0.1 }.joined(separator: "&")
}

struct PathsResponse: Decodable {
    let total: Int?
    let paths: [String]?
}

/// Every image path of the view, in the server's order, without row data (`paths=1`). Empty when
/// the view has no such list or the server does not know `paths=1` (it then sends a normal page).
func fetchPaths(_ s: Source) async throws -> [String] {
    let req: (String, [(String, String)])? = s.kind == .global ? ("/search", searchItems(s, 0)) : listRequest(s, 0)
    guard let (route, items) = req else { return [] }
    return try await API.$colScope.withValue(s.v3 ? "" : (s.col ?? "")) {
        try await API.$v5Scope.withValue(s.v5 == true) {
            try await API.get(PathsResponse.self, route, items: items + [("paths", "1")]).paths ?? []
        }
    }
}

/// Query of a `/search` view (All albums, filtered search, id search). Shared by the page fetch and `fetchPaths`.
private func searchItems(_ s: Source, _ page: Int) -> [(String, String)] {
    // /search answers from the server's search index (one page at a time, no scan of every album)
    var items: [(String, String)] = [("page", String(page)), ("per", "200")]
    items += withPermaExclude(s.filter, keep: []).items()
    // V5 is its own version in the search index now (ver=v5), same route as 4.5 / V3
    if s.v5 == true { items.append(("ver", "v5")) } else if s.v3 { items.append(("ver", "v3")) }
    if let e = s.filter.expr { items.append(("expr", e)) }
    if let sc = s.filter.searchScope, !sc.isEmpty { items.append(("scope", sc)) }
    let gb = s.filter.groupBy ?? ""
    if gb == "char" || gb == "mix" {
        items.append(("group", gb))          // #89: headers per character / mix, sorted inside each
    } else if gb == "pose" {
        // #89: album headers (the server's default grouping), sorted inside each album
    } else if !s.v3 && !s.filter.series.isEmpty {
        items.append(("group", "char"))      // a series search is grouped by character, like the web gallery
    } else if !s.filter.sort.isEmpty && !s.isIdSearch {
        items.append(("flat", "1"))          // a sort across every album is one list, not one per album
    }
    return items
}

/// #89: a Search tab view with group headers (Group by pose / character / mix).
func searchGrouped(_ s: Source) -> Bool { s.kind == .global && !(s.filter.groupBy ?? "").isEmpty }

private func fetchPageScoped(_ s: Source, _ page: Int) async throws -> ([Row], Int) {
    if let (route, items) = listRequest(s, page) {
        let r = try await API.get(RowsResponse.self, route, items: items)
        if let g = r.groups, let k = poseGroupKey(s) { PoseGroupStore.shared.set(k, g) }
        return (r.rows, r.total ?? r.rows.count)
    }
    switch s.kind {
    case .album, .label, .unlabeled, .posetag, .xalbum:
        return ([], 0)      // handled by listRequest above
    case .global:
        let items = searchItems(s, page)
        let r = try await API.get(RowsResponse.self, "/search", items: items)
        if page == 0, let g = r.groups, let k = poseGroupKey(s) { PoseGroupStore.shared.set(k, g) }
        if page == 0 {
            // asked separately, after the page: counting costs the server a second search
            let countItems = items.filter { $0.0 != "per" } + [("per", "1"), ("hidden", "1")]
            Task {
                let n = (try? await API.get(RowsResponse.self, "/search", items: countItems))?.hidden ?? 0
                await MainActor.run { HiddenCounts.shared.set(s, n) }
            }
        }
        return (r.rows, r.total ?? r.rows.count)
    case .mix:
        return try await oneShot("mix:" + s.name, page)
    case .query:
        return try await oneShot(s.name, page)
    case .paths:
        if page > 0 { return ([], 0) }
        return (s.paths.map { Row(path: $0) }, s.paths.count)
    }
}

// MARK: - Facets (value -> count maps for the filter panel)

struct FacetsResponse: Decodable {
    var total: Int = 0
    var labels: [String: Int] = [:]
    var chars: [String: Int] = [:]
    var series: [String: Int] = [:]
    var mixes: [String: Int] = [:]
    var chunks: [String: Int] = [:]
    var styles: [String: Int] = [:]
    /// /searchfacets while the server's search index is still building (first minutes after a start)
    var indexed: Bool = true

    enum K: String, CodingKey { case total, labels, chars, series, mixes, chunks, styles, indexed }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        total = (try? c.decode(Int.self, forKey: .total)) ?? 0
        labels = (try? c.decode([String: Int].self, forKey: .labels)) ?? [:]
        chars = (try? c.decode([String: Int].self, forKey: .chars)) ?? [:]
        series = (try? c.decode([String: Int].self, forKey: .series)) ?? [:]
        mixes = (try? c.decode([String: Int].self, forKey: .mixes)) ?? [:]
        chunks = (try? c.decode([String: Int].self, forKey: .chunks)) ?? [:]
        styles = (try? c.decode([String: Int].self, forKey: .styles)) ?? [:]
        indexed = (try? c.decode(Bool.self, forKey: .indexed)) ?? true
    }
}

func fetchFacets(_ s: Source) async throws -> FacetsResponse {
    try await API.$colScope.withValue(s.v3 ? "" : (s.col ?? "")) { try await fetchFacetsScoped(s) }
}

private func fetchFacetsScoped(_ s: Source) async throws -> FacetsResponse {
    // #88: an album's facets from the search index (one indexed query, ~0.1-0.2 s) instead of the
    // /facets scan of every row (1-1.6 s, again after every label change). Hide-posed has no index
    // form, so that view keeps /facets; so does the first minute after a server start.
    if s.kind == .album && s.filter.hidePosed != true {
        var items: [(String, String)] = [("album", s.name)]
        let v5 = s.v5 == true || (s.v3 && (API.v5Scope ?? API.v5))     // V5 albums ride on the V3 routes
        if v5 { items.append(("ver", "v5")) } else if s.v3 { items.append(("ver", "v3")) }
        items += s.filter.items()
        if let r = try? await API.get(FacetsResponse.self, "/searchfacets", items: items), r.indexed {
            return r
        }
    }
    // #90: a pose drawer view (picked pose labels, any / all, + framing / secondary sub) had no counts,
    // so its Filters sheet listed every label as "Not in this view". Counted by the search index with
    // the same labels as one expr; scope "all" = the three versions added up.
    if s.kind == .posetag, let tags = s.tags, !tags.isEmpty {
        var all: [[[String]]] = (s.filter.labelOr || tags.count == 1)
            ? [tags.map { ["label", $0] }] : tags.map { [["label", $0]] }
        if let sb = s.sub, !sb.isEmpty { all.append([["label", sb]]) }
        let body: [String: Any] = ["all": all, "not": [[String]]()]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            return FacetsResponse()
        }
        let expr = String(decoding: data, as: UTF8.self)
        let vers: [String] = s.scope == "all" ? ["45", "v3", "v5"] : [s.scope == "v3" ? "v3" : (s.scope == "v5" ? "v5" : "45")]
        var out = FacetsResponse()
        for v in vers {
            var items: [(String, String)] = [("expr", expr)]
            if v != "45" { items.append(("ver", v)) }
            var f = s.filter
            f.labelOr = false           // in a pose view this flag is the drawer's any / all, not the filters'
            items += f.items()
            guard let r = try? await API.get(FacetsResponse.self, "/searchfacets", items: items), r.indexed else { continue }
            out.total += r.total
            for (k, n) in r.labels { out.labels[k, default: 0] += n }
            for (k, n) in r.chars { out.chars[k, default: 0] += n }
            for (k, n) in r.series { out.series[k, default: 0] += n }
            for (k, n) in r.mixes { out.mixes[k, default: 0] += n }
            for (k, n) in r.chunks { out.chunks[k, default: 0] += n }
            for (k, n) in r.styles { out.styles[k, default: 0] += n }
        }
        // #97: some drawer images are not in the search index, so Chars came back empty. Count those
        // views from the drawer's own rows.
        if out.chars.isEmpty {
            var items: [(String, String)] = [("source", "posetag"), ("scope", s.scope ?? "v45"),
                                             ("mode", s.filter.labelOr ? "any" : "all")]
            tags.forEach { items.append(("tag", $0)) }
            if s.poseBase == true {
                items.append(("base", "1"))
                if let sb = s.sub, !sb.isEmpty { items.append(("sub", sb)) }
            }
            let ptKeys: Set<String> = ["label", "exclude", "char", "mix", "pid", "fav", "qt", "qt_exclude"]
            items += s.filter.items().filter { ptKeys.contains($0.0) }
            if let r = try? await API.get(FacetsResponse.self, "/facets", items: items) {
                out.chars = r.chars
                out.series = r.series
                if out.labels.isEmpty { out.labels = r.labels }
                if out.total == 0 { out.total = r.total }
            }
        }
        return out
    }
    var items: [(String, String)] = []
    switch s.kind {
    case .album:
        items = [("name", s.name)]
    case .label:
        items = [("label", s.name), ("source", "label")]
        if let p = s.pose { items.append(("pose", p)) }
    case .xalbum:
        items = [("name", s.name), ("source", "xalbum"), ("rated", s.rated ?? "unrated")]
        if let t = s.pose, !t.isEmpty { items.append(("tag", t)) }
    case .global:
        // counting every album at once is only sensible once something narrows it
        if !s.filter.isActive { return FacetsResponse() }
        items = s.v5 == true ? [("ver", "v5")] : (s.v3 ? [("ver", "v3")] : [])
    default:
        return FacetsResponse()
    }
    var f = s.filter
    if s.kind == .label && s.pose == nil { f.include = [] }
    items += f.items()
    if s.kind == .global, let e = s.filter.expr { items.append(("expr", e)) }
    if s.kind == .global, let sc = s.filter.searchScope, !sc.isEmpty { items.append(("scope", sc)) }
    let path = s.kind == .global ? "/searchfacets" : (s.v3 ? "/v3facets" : "/facets")
    return try await API.get(FacetsResponse.self, path, items: items)
}

// MARK: - Sort choices (the top-right sort button)

enum SortOption {
    static let all: [(key: String, title: String)] = [
        ("", "Default order"),
        ("date:desc", "Date, newest first"), ("date:asc", "Date, oldest first"),
        ("name", "Name"), ("character", "Character"),
        ("poselabel", "Tags (pose label)"), ("metalabel", "Tags (meta label)"),
        ("mix", "Mix id"), ("pid", "Prompt id"), ("t3", "Similar prompts"), ("template", "Template id"),
        ("rating:desc", "Rating"), ("seed", "Seed"),
    ]

    static func title(_ key: String) -> String {
        all.first { $0.key == key }?.title ?? key
    }
}

// MARK: - Label catalog (names, which are meta labels)

@MainActor
final class LabelCatalog: ObservableObject {
    static let shared = LabelCatalog()
    @Published var names: [String] = []
    @Published var meta: Set<String> = []
    private var loadedV3: Bool? = nil
    private var loadedV5 = false

    func load(v3: Bool) async {
        if loadedV3 == v3 && loadedV5 == API.v5 { return }
        do {
            let r = try await API.get(LabelsResponse.self, v3 ? "/v3labels" : "/labels", ["counts": "1"])
            var all = Set(r.all)
            for k in (r.counts ?? [:]).keys { all.insert(k) }
            names = all.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            meta = Set((r.meta ?? []).map { $0.lowercased() })
            loadedV3 = v3
            loadedV5 = API.v5
        } catch {
            // keep whatever we had; the filter panel still works from facets
        }
    }

    func isMeta(_ name: String) -> Bool { meta.contains(name.lowercased()) }
}

// MARK: - Ratings / favorites store (GET /fav)

@MainActor
final class RatingsStore: ObservableObject {
    static let shared = RatingsStore()
    @Published private(set) var version = 0
    private(set) var stars: [String: Int] = [:]
    private(set) var favs: Set<String> = []
    private(set) var favsV3: Set<String> = []
    private(set) var favMixes: Set<String> = []
    private(set) var favMixesV3: Set<String> = []

    func refresh() async {
        guard let any = try? await API.getAny("/fav"), let d = any as? [String: Any] else { return }
        if let s = d["stars"] as? [String: Any] {
            var m: [String: Int] = [:]
            for (k, v) in s { if let n = v as? Int { m[k] = n } else if let n = v as? NSNumber { m[k] = n.intValue } }
            stars = m
        }
        func keys(_ v: Any?) -> Set<String> {
            if let dd = v as? [String: Any] { return Set(dd.keys) }
            if let aa = v as? [String] { return Set(aa) }
            return []
        }
        favs = keys(d["images"])
        favsV3 = keys(d["images_v3"])
        favMixes = keys(d["mixes"])
        favMixesV3 = keys(d["mixes_v3"])
        version += 1
    }

    func star(_ path: String, fallback: Int?) -> Int { stars[path] ?? fallback ?? 0 }
    func isFav(_ path: String, v3: Bool) -> Bool { (v3 ? favsV3 : favs).contains(path) }
    func isFavMix(_ name: String, v3: Bool) -> Bool { (v3 ? favMixesV3 : favMixes).contains(name) }

    func setStar(_ path: String, _ v: Int) { stars[path] = v; version += 1 }

    func setFav(_ path: String, v3: Bool, on: Bool) {
        if v3 { if on { favsV3.insert(path) } else { favsV3.remove(path) } }
        else { if on { favs.insert(path) } else { favs.remove(path) } }
        version += 1
    }

    func setFavMix(_ name: String, v3: Bool, on: Bool) {
        if v3 { if on { favMixesV3.insert(name) } else { favMixesV3.remove(name) } }
        else { if on { favMixes.insert(name) } else { favMixes.remove(name) } }
        version += 1
    }
}

// MARK: - Bookmarks (saved views) and pinned filters

@MainActor
final class BookmarkStore: ObservableObject {
    static let shared = BookmarkStore()
    private static let key = "view_bookmarks"
    private static let cap = 30
    @Published private(set) var items: [Source] = []

    init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: Self.key),
           let a = try? JSONDecoder().decode([Source].self, from: d) {
            items = a
        } else {
            items = []
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(Array(items.prefix(Self.cap))) {
            UserDefaults.standard.set(d, forKey: Self.key)
        }
    }

    func contains(_ s: Source) -> Bool { items.contains(s) }

    // MARK: names the user gives a bookmark (#74 item 10), keyed by the saved view itself
    private static let namesKey = "view_bookmark_names"
    @Published private(set) var names: [String: String] =
        (UserDefaults.standard.dictionary(forKey: "view_bookmark_names") as? [String: String]) ?? [:]

    private func nameKey(_ s: Source) -> String {
        (try? JSONEncoder().encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? s.title
    }

    func name(_ s: Source) -> String { names[nameKey(s)] ?? s.title }

    func rename(_ s: Source, to n: String) {
        let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
        names[nameKey(s)] = t.isEmpty ? nil : t
        UserDefaults.standard.set(names, forKey: Self.namesKey)
    }

    func toggle(_ s: Source) {
        if let i = items.firstIndex(of: s) { items.remove(at: i) }
        else { items.insert(s, at: 0); items = Array(items.prefix(Self.cap)) }
        save()
    }

    func remove(at offsets: IndexSet) {
        for i in offsets.sorted(by: >) where i < items.count { items.remove(at: i) }
        save()
    }
}

enum PinnedFilters {
    private static let key = "pinned_filters"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: "pinFilters") }

    static func save(_ f: FilterState) {
        if let d = try? JSONEncoder().encode(f) { UserDefaults.standard.set(d, forKey: key) }
    }

    static func load() -> FilterState? {
        guard isOn, let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(FilterState.self, from: d)
    }
}
