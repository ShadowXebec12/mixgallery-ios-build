import Foundation

// MARK: - Filters (same parameters the web gallery sends)

struct FilterState: Hashable {
    var include: [String] = []   // label include (all must match)
    var exclude: [String] = []   // label exclude
    var chars: [String] = []
    var series: [String] = []
    var styles: [String] = []
    var mixes: [String] = []
    var chunks: [String] = []
    var fav = false
    var dateFrom = ""
    var dateTo = ""
    var sort = ""

    var activeCount: Int {
        include.count + exclude.count + chars.count + series.count + styles.count + mixes.count
            + chunks.count + (fav ? 1 : 0) + (dateFrom.isEmpty ? 0 : 1) + (dateTo.isEmpty ? 0 : 1)
    }

    var isActive: Bool { activeCount > 0 || !sort.isEmpty }

    func items() -> [(String, String)] {
        var o: [(String, String)] = []
        include.forEach { o.append(("label", $0)) }
        exclude.forEach { o.append(("exclude", $0)) }
        chars.forEach { o.append(("char", $0)) }
        series.forEach { o.append(("series", $0)) }
        styles.forEach { o.append(("style", $0)) }
        mixes.forEach { o.append(("mix", $0)) }
        chunks.forEach { o.append(("chunk", $0)) }
        if fav { o.append(("fav", "1")) }
        if !dateFrom.isEmpty { o.append(("date_from", dateFrom)) }
        if !dateTo.isEmpty { o.append(("date_to", dateTo)) }
        if !sort.isEmpty { o.append(("sort", sort)) }
        return o
    }
}

// MARK: - What the grid is showing

struct Source: Hashable {
    enum Kind: String, Hashable { case album, label, mix, query }

    var kind: Kind
    var name: String
    var pose: String? = nil      // label scoped to one album
    var v3 = false
    var filter = FilterState()

    var title: String {
        switch kind {
        case .album: return (v3 ? "V3 " : "") + name
        case .label: return "# " + name + (pose.map { " in " + $0 } ?? "")
        case .mix: return "mix " + name
        case .query: return name
        }
    }

    var albumName: String? {
        switch kind {
        case .album: return name
        case .label: return pose
        default: return nil
        }
    }

    var supportsFilters: Bool { kind == .album || kind == .label }
}

private func oneShot(_ q: String, _ page: Int) async throws -> ([Row], Int) {
    if page > 0 { return ([], 0) }
    let r = try await API.get(RowsResponse.self, "/idsearch", ["q": q])
    return (r.rows, r.rows.count)
}

func fetchPage(_ s: Source, _ page: Int) async throws -> ([Row], Int) {
    switch s.kind {
    case .album:
        var items: [(String, String)] = [("name", s.name), ("page", String(page)), ("per", "200")]
        items += s.filter.items()
        let r = try await API.get(RowsResponse.self, s.v3 ? "/v3pose" : "/pose", items: items)
        return (r.rows, r.total ?? r.rows.count)
    case .label:
        var items: [(String, String)] = [("label", s.name), ("page", String(page)), ("per", "200")]
        if let p = s.pose { items.append(("pose", p)) }
        // the primary label is `label`; extra include labels are only meaningful when scoped to an album
        var f = s.filter
        if s.pose == nil { f.include = [] }
        items += f.items()
        let r = try await API.get(RowsResponse.self, "/labelfilter", items: items)
        return (r.rows, r.total ?? r.rows.count)
    case .mix:
        return try await oneShot("mix:" + s.name, page)
    case .query:
        return try await oneShot(s.name, page)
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

    enum K: String, CodingKey { case total, labels, chars, series, mixes, chunks, styles }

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
    }
}

func fetchFacets(_ s: Source) async throws -> FacetsResponse {
    var items: [(String, String)] = []
    switch s.kind {
    case .album:
        items = [("name", s.name)]
    case .label:
        items = [("label", s.name), ("source", "label")]
        if let p = s.pose { items.append(("pose", p)) }
    default:
        return FacetsResponse()
    }
    var f = s.filter
    if s.kind == .label && s.pose == nil { f.include = [] }
    items += f.items()
    return try await API.get(FacetsResponse.self, s.v3 ? "/v3facets" : "/facets", items: items)
}

// MARK: - Label catalog (names, which are meta labels)

@MainActor
final class LabelCatalog: ObservableObject {
    static let shared = LabelCatalog()
    @Published var names: [String] = []
    @Published var meta: Set<String> = []
    private var loadedV3: Bool? = nil

    func load(v3: Bool) async {
        if loadedV3 == v3 { return }
        do {
            let r = try await API.get(LabelsResponse.self, v3 ? "/v3labels" : "/labels", ["counts": "1"])
            names = r.all
            meta = Set((r.meta ?? []).map { $0.lowercased() })
            loadedV3 = v3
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
    private(set) var stars: [String: Int] = [:]
    private(set) var favs: Set<String> = []
    private(set) var favsV3: Set<String> = []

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
    }

    func star(_ path: String, fallback: Int?) -> Int { stars[path] ?? fallback ?? 0 }
    func isFav(_ path: String, v3: Bool) -> Bool { (v3 ? favsV3 : favs).contains(path) }

    func setStar(_ path: String, _ v: Int) { stars[path] = v }
    func setFav(_ path: String, v3: Bool, on: Bool) {
        if v3 { if on { favsV3.insert(path) } else { favsV3.remove(path) } }
        else { if on { favs.insert(path) } else { favs.remove(path) } }
    }
}
