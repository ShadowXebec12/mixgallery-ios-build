import SwiftUI

// MARK: - Things the global search can match against (loaded once, filtered on the phone)

struct CountedName: Identifiable, Hashable {
    let name: String
    let count: Int
    var key: String = ""        // series: the server key; otherwise unused
    var id: String { key.isEmpty ? name : key }
}

@MainActor
final class SearchCatalog: ObservableObject {
    static let shared = SearchCatalog()
    @Published var chars: [CountedName] = []
    @Published var series: [CountedName] = []
    @Published var albums: [CountedName] = []
    @Published var labels: [CountedName] = []
    /// #90: mixes of this version with their counts (key = mix id); empty until the counts are in
    @Published var mixes: [CountedName] = []
    @Published var loading = false
    /// "45" | "v3" | "v5": the version the lists above are for
    @Published private(set) var ver = ""

    // #90: ONE list of names for every version (your labels from label_groups.txt + every DOpus label,
    // every character, every series); only the counts differ per version and come from the search
    // index (/searchfacets?ver=). V5 used to get V3's album label list and V3 / V5 had no series.
    private var labelNames: [String] = []
    private var charNames: [String] = []
    private var seriesAll: [(key: String, label: String)] = []
    private var facetsByVer: [String: FacetsResponse] = [:]
    private var albumsByVer: [String: [CountedName]] = [:]
    private var want = ""

    static func verKey(v3: Bool, v5: Bool) -> String { v5 ? "v5" : (v3 ? "v3" : "45") }

    func load(v3: Bool, v5: Bool = false, force: Bool = false) async {
        let key = Self.verKey(v3: v3, v5: v5)
        want = key
        if !force && ver == key && facetsByVer[key] != nil { return }
        loading = true
        defer { if want == key { loading = false } }
        await loadNames()
        if want != key { return }
        publish(key)                     // names at once (counts from the cache, or 0 until they arrive)
        var items: [(String, String)] = []
        if key != "45" { items.append(("ver", key)) }
        if let f = try? await API.get(FacetsResponse.self, "/searchfacets", items: items), f.indexed {
            facetsByVer[key] = f
        } else if facetsByVer[key] == nil, key != "v5",
                  let r = try? await API.get(LabelsResponse.self, key == "v3" ? "/v3labels" : "/labels", ["counts": "1"]) {
            var f = FacetsResponse()          // index still building after a server start: album counts
            f.labels = r.counts ?? [:]
            facetsByVer[key] = f
        }
        if albumsByVer[key] == nil {
            // V5 albums ride on the /v3 routes with ver=5 (as API.urlItems does for a V5 view)
            if let poses = try? await API.get([Pose].self, key == "45" ? "/poses" : "/v3poses",
                                              items: key == "v5" ? [("ver", "5")] : []) {
                albumsByVer[key] = poses.map { CountedName(name: $0.pose, count: $0.count) }
            }
        }
        if want == key { publish(key) }
    }

    /// the version-independent name lists, once (again after a failed try)
    private func loadNames() async {
        if !labelNames.isEmpty && !charNames.isEmpty && !seriesAll.isEmpty { return }
        await LabelGroups.shared.loadFile()
        var names: [String] = []
        var seen = Set<String>()
        func add(_ n: String) { if seen.insert(n.lowercased()).inserted { names.append(n) } }
        for g in LabelGroups.shared.fileOrder { for l in LabelGroups.shared.fileGroups[g] ?? [] { add(l) } }
        if let r = try? await API.get(LabelsResponse.self, "/labels", ["counts": "1"]) {
            r.all.forEach(add)
            (r.counts ?? [:]).keys.sorted().forEach(add)
        }
        if !names.isEmpty { labelNames = names }
        if charNames.isEmpty, let any = try? await API.getAny("/chars"), let d = any as? [String: Any] {
            let counts = (d["counts"] as? [String: Any]) ?? [:]
            charNames = (d["all"] as? [String]) ?? Array(counts.keys)
        }
        if seriesAll.isEmpty, let any = try? await API.getAny("/series"), let d = any as? [String: Any] {
            let all = (d["all"] as? [String: Any]) ?? [:]
            seriesAll = all.map { k, v in (key: k, label: ((v as? [String: Any])?["label"] as? String) ?? k) }
                .sorted { $0.label < $1.label }
        }
    }

    private func publish(_ key: String) {
        let f = facetsByVer[key] ?? FacetsResponse()
        let lc = Dictionary(f.labels.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: +)
        var seen = Set<String>()
        var ls = labelNames.filter { seen.insert($0.lowercased()).inserted }.map { CountedName(name: $0, count: lc[$0.lowercased()] ?? 0) }
        for (n, c) in f.labels where seen.insert(n.lowercased()).inserted { ls.append(CountedName(name: n, count: c)) }
        labels = ls.sorted { $0.count > $1.count }
        seen = []
        var cs = charNames.filter { seen.insert($0.lowercased()).inserted }.map { CountedName(name: $0, count: f.chars[$0] ?? 0) }
        for (n, c) in f.chars where seen.insert(n.lowercased()).inserted { cs.append(CountedName(name: n, count: c)) }
        chars = cs.sorted { $0.count > $1.count }
        var keys = Set<String>()
        var ss = seriesAll.map { s -> CountedName in keys.insert(s.key); return CountedName(name: s.label, count: f.series[s.key] ?? 0, key: s.key) }
        for (k, c) in f.series where !keys.contains(k) { ss.append(CountedName(name: k, count: c, key: k)) }
        series = ss.sorted { $0.count > $1.count }
        let titles = MixStore.shared.titles
        mixes = f.mixes.map { CountedName(name: titles[$0.key] ?? $0.key, count: $0.value, key: $0.key) }
            .sorted { $0.count > $1.count }
        albums = albumsByVer[key] ?? []
        ver = key
    }
}

// MARK: - Recent searches

@MainActor
final class RecentSearches: ObservableObject {
    static let shared = RecentSearches()
    private static let key = "search_history"
    private static let oldKey = "recent_searches"
    struct Entry: Codable, Hashable {
        var source: Source
        var last: Date
        var count: Int
    }
    /// newest use first; no limit; a repeat search bumps its count and date
    @Published private(set) var entries: [Entry] = []
    var items: [Source] { entries.map { $0.source } }

    init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let a = try? JSONDecoder().decode([Entry].self, from: d) {
            entries = a
        } else if let d = UserDefaults.standard.data(forKey: Self.oldKey), let a = try? JSONDecoder().decode([Source].self, from: d) {
            entries = a.enumerated().map { Entry(source: $1, last: Date().addingTimeInterval(-Double($0)), count: 1) }
        } else {
            entries = []
        }
    }

    func add(_ s: Source) {
        if let i = entries.firstIndex(where: { $0.source == s }) {
            var e = entries.remove(at: i)
            e.count += 1
            e.last = Date()
            entries.insert(e, at: 0)
        } else {
            entries.insert(Entry(source: s, last: Date(), count: 1), at: 0)
        }
        save()
    }

    func remove(_ s: Source) { entries.removeAll { $0.source == s }; save() }

    func clear() {
        entries = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(d, forKey: Self.key) }
    }
}

/// Search history: every search, with date and use count; sort Newest / Oldest / Most used.
struct SearchHistorySheet: View {
    let onPick: (Source) -> Void
    @ObservedObject private var store = RecentSearches.shared
    @State private var sort = 0
    @State private var q = ""
    @Environment(\.dismiss) private var dismiss

    private var shown: [RecentSearches.Entry] {
        let base = store.entries.filter { q.isEmpty || $0.source.title.localizedCaseInsensitiveContains(q)
            || ($0.source.filter.exprText ?? "").localizedCaseInsensitiveContains(q) }
        switch sort {
        case 1: return base.sorted { $0.last < $1.last }
        case 2: return base.sorted { $0.count != $1.count ? $0.count > $1.count : $0.last > $1.last }
        default: return base
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Sort", selection: $sort) {
                    Text("Newest").tag(0)
                    Text("Oldest").tag(1)
                    Text("Most used").tag(2)
                }
                .pickerStyle(.segmented)
                ForEach(shown, id: \.self) { e in
                    Button { onPick(e.source); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.source.filter.exprText ?? e.source.title).lineLimit(2)
                            Text(e.last.formatted(date: .abbreviated, time: .shortened) + "  ·  used \(e.count)x")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button("Remove", role: .destructive) { store.remove(e.source) } }
                }
            }
            .searchable(text: $q, prompt: "Search history")
            .navigationTitle("Search history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Character / Series / Mix facet: the whole list, searchable, Most used or A-Z (not just the top 40).
struct FacetPickerSheet: View {
    let title: String
    let list: [CountedName]
    /// every ticked row, in the order they were ticked (called once, on Done)
    let onDone: ([CountedName]) -> Void
    @State private var picked: [String]
    @State private var q = ""
    /// 0 = most used, 1 = A-Z, 2 = the order of `list` (label groups: label_groups.txt order, the default there)
    @State private var sort: Int
    let fileOrder: Bool
    @Environment(\.dismiss) private var dismiss

    /// selected = lowercased ids already in the search, shown ticked
    init(title: String, list: [CountedName], selected: Set<String>, fileOrder: Bool = false,
         onDone: @escaping ([CountedName]) -> Void) {
        self.title = title
        self.list = list
        self.onDone = onDone
        self.fileOrder = fileOrder
        _sort = State(initialValue: fileOrder ? 2 : 0)
        _picked = State(initialValue: list.filter { selected.contains($0.id.lowercased()) }.map { $0.id })
    }

    private func toggle(_ id: String) {
        if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else { picked.append(id) }
    }

    private func finish() {
        let byId = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        onDone(picked.compactMap { byId[$0] })
        dismiss()
    }

    private var shown: [CountedName] {
        let base = list.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
        switch sort {
        case 1: return base.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case 2: return base
        default: return base.sorted { $0.count > $1.count }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Sort", selection: $sort) {
                    if fileOrder { Text("Your order").tag(2) }
                    Text("Most used").tag(0)
                    Text("A-Z").tag(1)
                }
                .pickerStyle(.segmented)
                ForEach(shown) { c in
                    Button { toggle(c.id) } label: {
                        HStack {
                            Image(systemName: picked.contains(c.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(picked.contains(c.id) ? .accentColor : .secondary)
                            Text(c.name).lineLimit(2)
                                .foregroundColor(c.count == 0 ? .secondary : .primary)
                            Spacer()
                            Text(c.count.formatted()).font(.footnote).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchable(text: $q, prompt: "Search " + title.lowercased())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(picked.isEmpty ? "Done" : "Done (\(picked.count))") { finish() }
                        .accessibilityIdentifier("facet-done")
                }
            }
        }
    }
}

// MARK: - Search terms with AND / OR / NOT (sent to /search as expr=)

struct SearchTerm: Codable, Hashable, Identifiable {
    var kind: String        // label | char | series | mix | chunk | name
    var value: String
    var op: String          // how it joins the term before it: and | or | not (first term: and | not)
    var title: String? = nil
    var id: String { kind + ":" + value }

    var display: String { title ?? value }

    static func exprJSON(_ terms: [SearchTerm]) -> String? {
        var groups: [[[String]]] = []
        var nots: [[String]] = []
        for t in terms {
            let pair = [t.kind, t.value]
            switch t.op {
            case "not": nots.append(pair)
            case "or" where !groups.isEmpty: groups[groups.count - 1].append(pair)
            default: groups.append([pair])
            }
        }
        if groups.isEmpty && nots.isEmpty { return nil }
        let d: [String: Any] = ["all": groups, "not": nots]
        guard let data = try? JSONSerialization.data(withJSONObject: d) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func text(_ terms: [SearchTerm]) -> String {
        // same grouping as exprJSON; an OR group gets brackets when something else is ANDed / NOTed with it
        var groups: [[String]] = []
        var nots: [String] = []
        for t in terms {
            switch t.op {
            case "not": nots.append(t.display)
            case "or" where !groups.isEmpty: groups[groups.count - 1].append(t.display)
            default: groups.append([t.display])
            }
        }
        let wrap = groups.count > 1 || !nots.isEmpty
        var out = groups.map { (g: [String]) -> String in
            let s = g.joined(separator: " OR ")
            return g.count > 1 && wrap ? "(" + s + ")" : s
        }.joined(separator: " AND ")
        for n in nots { out += (out.isEmpty ? "NOT " : " NOT ") + n }
        return out
    }
}

// MARK: - Saved and pinned searches (on the phone, like bookmarks)

struct SavedSearch: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var terms: [SearchTerm]
    var v3: Bool
    var v5: Bool? = nil
    var fav: Bool
    var pinned: Bool
    /// #89 scope ("pose" / "nopose", nil = all) and grouping ("pose" / "char" / "mix"); optional so
    /// saved searches from older builds still decode
    var scope: String? = nil
    var groupBy: String? = nil
}

@MainActor
final class SavedSearchStore: ObservableObject {
    static let shared = SavedSearchStore()
    private static let key = "saved_searches"
    @Published private(set) var items: [SavedSearch] = []

    init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let a = try? JSONDecoder().decode([SavedSearch].self, from: d) {
            items = a
        }
    }

    var pinned: [SavedSearch] { items.filter { $0.pinned } }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    func add(_ s: SavedSearch) { items.insert(s, at: 0); items = Array(items.prefix(100)); save() }
    func remove(_ id: String) { items.removeAll { $0.id == id }; save() }
    func togglePin(_ id: String) { if let i = items.firstIndex(where: { $0.id == id }) { items[i].pinned.toggle(); save() } }
    func rename(_ id: String, _ n: String) {
        let t = n.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty, let i = items.firstIndex(where: { $0.id == id }) { items[i].name = t; save() }
    }
}

// MARK: - The Search tab: terms, suggestions while typing, live grid on the spot

struct SearchTab: View {
    @State private var query = ""
    @State private var v3 = false
    @State private var v5 = false
    @State private var col: String? = nil      // "v4" / "v45c": the V4 / v4.5 curated albums
    @State private var fav = false
    /// #89: "" = all images, "pose" = pose dir images only, "nopose" = images in no pose dir
    @AppStorage("search_scope") private var scope = ""
    /// #89: "" = no groups, "pose" / "char" / "mix" = collapsible headers per pose album / character / mix
    @AppStorage("search_group") private var groupBy = ""
    @State private var terms: [SearchTerm] = []
    @State private var live: Source = Source(kind: .global, name: "")
    @State private var path: [Source] = []
    @State private var promptHits: [String] = []
    @State private var promptBusy = false
    @State private var showSaved = false
    @State private var naming = false
    @State private var newName = ""
    @State private var pinOnSave = false
    @State private var facetSheet: String?
    @State private var showHistory = false
    /// #90 top bar toggles: results update as you type / the facet chip rows hidden
    @AppStorage("search_live_typing") private var liveTyping = false
    @AppStorage("search_hide_chips") private var hideChips = false
    /// live typing: the term the typed text stands for right now (not added to the terms yet)
    @State private var liveTerm: SearchTerm?
    @ObservedObject private var labelGroups = LabelGroups.shared
    @ObservedObject private var catalog = SearchCatalog.shared
    @ObservedObject private var mixStore = MixStore.shared
    @ObservedObject private var recents = RecentSearches.shared
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @ObservedObject private var saved = SavedSearchStore.shared
    @FocusState private var focused: Bool

    /// typed text without a leading - (NOT) or | (OR)
    private var q: String {
        var t = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("-") || t.hasPrefix("|") { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return t
    }
    private var typedOp: String {
        let t = query.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("-") ? "not" : (t.hasPrefix("|") ? "or" : "and")
    }
    private var hasSearch: Bool { !terms.isEmpty || fav }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                termBar
                if !hideChips { facetRow }
                if !q.isEmpty && liveTyping && liveTerm != nil {
                    liveStrip
                    resultBar
                    SourceView(source: $live)
                        .id(live.identityIgnoringSort)
                } else if !q.isEmpty {
                    List { suggestions }.listStyle(.plain)
                } else if hasSearch {
                    resultBar
                    SourceView(source: $live)
                        .id(live.identityIgnoringSort)
                } else {
                    List { emptyState }.listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // #90: search as you type on / off, facet chip rows shown / hidden
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { liveTyping.toggle() } label: {
                        Image(systemName: liveTyping ? "bolt.circle.fill" : "bolt.circle")
                    }
                    .accessibilityLabel(liveTyping ? "Search as you type: on" : "Search as you type: off")
                    .accessibilityIdentifier("search-live-toggle")
                    Button { hideChips.toggle() } label: {
                        Image(systemName: hideChips ? "chevron.down.circle" : "chevron.up.circle")
                    }
                    .accessibilityLabel(hideChips ? "Show chip rows" : "Hide chip rows")
                    .accessibilityIdentifier("search-chips-toggle")
                }
            }
            .navigationDestination(for: Source.self) { s in PushedSource(source: s) }
        }
        .sheet(isPresented: $showSaved) {
            SavedSheet(onSearch: { s in load(s); showSaved = false },
                       onBookmark: { b in showSaved = false; path.append(b) })
        }
        .sheet(isPresented: $showHistory) { SearchHistorySheet { s in path.append(s) } }
        .alert("Name this search", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") {
                saved.add(SavedSearch(name: newName.isEmpty ? SearchTerm.text(terms) : newName,
                                      terms: terms, v3: v3, v5: v5, fav: fav, pinned: pinOnSave,
                                      scope: scope.isEmpty ? nil : scope, groupBy: groupBy.isEmpty ? nil : groupBy))
            }
            Button("Cancel", role: .cancel) {}
        }
        .task {
            await mixStore.load()
            await catalog.load(v3: v3, v5: v5)
        }
        // #90: V5 has its own lists (it used to keep V3's) and every version loads again on a switch
        .onChange(of: v3) { now in Task { await catalog.load(v3: now, v5: v5) }; rebuild() }
        .onChange(of: v5) { now in Task { await catalog.load(v3: v3, v5: now) }; rebuild() }
        .task(id: liveTyping ? query : "") { await liveTick() }
        .onChange(of: liveTyping) { on in if !on { liveTerm = nil; rebuild() } }
        .onChange(of: fav) { _ in rebuild() }
        .onChange(of: scope) { _ in rebuild() }
        .onChange(of: groupBy) { _ in rebuild() }
    }

    // MARK: top: term chips with operator badges + the text box + Saved button

    private var termBar: some View {
        HStack(alignment: .top, spacing: 8) {
            WrapLayout(spacing: 5) {
                ForEach(Array(terms.enumerated()), id: \.element.id) { i, t in
                    if i > 0 || t.op == "not" {
                        Button { cycleOp(i) } label: {
                            Text(t.op.uppercased()).font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.6), lineWidth: 0.5))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search-op-\(i)")
                    }
                    if opensGroup(i) { groupMark("(") }
                    Button { removeTerm(i) } label: {
                        HStack(spacing: 4) {
                            Text(t.display).lineLimit(1).strikethrough(t.op == "not")
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .font(.footnote)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(chipColor(t).opacity(0.25), in: Capsule())
                        .foregroundColor(chipColor(t))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if i > 0 { Button("AND") { setOp(i, "and") }; Button("OR") { setOp(i, "or") } }
                        Button("NOT") { setOp(i, "not") }
                    }
                    if closesGroup(i) { groupMark(")") }
                }
                TextField(terms.isEmpty ? "Search all albums" : "Add...", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit {
                        guard !q.isEmpty else { return }
                        if liveTyping, let t = liveTerm { addTerm(t) }
                        else { addTerm(SearchTerm(kind: "name", value: q, op: typedOp, title: "name: " + q)) }
                    }
                    .frame(minWidth: 90)
                    .accessibilityIdentifier("search-field")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            Button { showSaved = true } label: {
                Image(systemName: "bookmark.square").font(.system(size: 18))
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .accessibilityIdentifier("search-saved")
        }
        .padding(.horizontal, 12).padding(.top, 6)
    }

    // MARK: facet chips: version, quick pickers, favorites, pinned searches

    private var facetRow: some View {
        WrapLayout(spacing: 6) {
            Menu {
                Button("4.5") { v5 = false; v3 = false; col = nil }
                Button("4.5 curated") { v5 = false; v3 = false; col = "v45c" }
                Button("V4") { v5 = false; v3 = false; col = "v4" }
                Button("V5") { v5 = true; v3 = true; col = nil }
                Button("V3") { v5 = false; v3 = true; col = nil }
            } label: { facet(v5 ? "V5 ▾" : (v3 ? "V3 ▾" : (col == "v4" ? "V4 ▾" : (col == "v45c" ? "4.5c ▾" : "4.5 ▾"))), on: true) }
            // #89: which images the search covers (default every NAI gens image but the excluded folders)
            Menu {
                pick("All images", scope == "") { scope = "" }
                pick("Pose dirs only", scope == "pose") { scope = "pose" }
                pick("Not in pose dirs", scope == "nopose") { scope = "nopose" }
            } label: { facet((scope == "pose" ? "Pose dirs" : (scope == "nopose" ? "Not in pose dirs" : "All imgs")) + " ▾", on: !scope.isEmpty) }
                .accessibilityIdentifier("search-scope")
            // #89: collapsible headers per pose album / character / mix
            Menu {
                pick("No groups", groupBy == "") { groupBy = "" }
                pick("Group by pose", groupBy == "pose") { groupBy = "pose" }
                pick("Group by character", groupBy == "char") { groupBy = "char" }
                pick("Group by mix", groupBy == "mix") { groupBy = "mix" }
            } label: { facet(groupBy.isEmpty ? "Group ▾" : "By " + (groupBy == "char" ? "character" : groupBy) + " ▾", on: !groupBy.isEmpty) }
                .accessibilityIdentifier("search-group")
            Button { facetSheet = "char" } label: { facet("Char ▾", on: terms.contains { $0.kind == "char" }) }
                .buttonStyle(.plain)
            Button { facetSheet = "series" } label: { facet("Series ▾", on: terms.contains { $0.kind == "series" }) }
                .buttonStyle(.plain)
            // #85: one chip per top-level group of label_groups.txt, in the file's order
            ForEach(facetGroups, id: \.self) { g in
                groupMenu(g == "Secondary pose" ? "Secondary" : g, g)
                if g == "Model" { groupMenu("Request", "Model / Request type") }
            }
            Button { facetSheet = "mix" } label: { facet("Mix ▾", on: terms.contains { $0.kind == "mix" }) }
                .buttonStyle(.plain)
            Button { fav.toggle() } label: { facet(fav ? "♥" : "♡", on: fav) }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .task { await labelGroups.loadFile() }
        .sheet(item: Binding(get: { facetSheet.map { FacetKind(id: $0) } }, set: { facetSheet = $0?.id })) { k in
            facetSheetView(k.id)
        }
    }

    /// the checkbox sheet of one facet: char | series | mix | label:<group of label_groups.txt>
    @ViewBuilder
    private func facetSheetView(_ id: String) -> some View {
        if id.hasPrefix("label:") {
            let group = String(id.dropFirst(6))
            let list = groupList(group)
            let low = Set(list.map { $0.name.lowercased() })
            FacetPickerSheet(title: group, list: list, selected: selected("label", low), fileOrder: true) { setFacet("label", low, $0) }
        } else if id == "char" {
            FacetPickerSheet(title: "Characters", list: catalog.chars, selected: selected("char", nil)) { setFacet("char", nil, $0) }
        } else if id == "series" {
            FacetPickerSheet(title: "Series", list: catalog.series, selected: selected("series", nil)) { setFacet("series", nil, $0) }
        } else {
            // #90: the mixes of this version with their counts (4.5's list only until those load)
            FacetPickerSheet(title: "Mixes",
                             list: catalog.ver == SearchCatalog.verKey(v3: v3, v5: v5) && !catalog.mixes.isEmpty
                                 ? catalog.mixes
                                 : mixStore.items.map { CountedName(name: $0.name ?? $0.id, count: $0.count, key: $0.id) },
                             selected: selected("mix", nil)) { setFacet("mix", nil, $0) }
        }
    }

    /// top-level groups of label_groups.txt in file order, Secondary pose right after Pose (the app's
    /// rule everywhere); the old fixed five until the file has loaded
    private var facetGroups: [String] {
        var g = labelGroups.fileOrder.filter { !$0.contains(" / ") }
        if g.isEmpty { return ["Pose", "Secondary pose", "Framing", "Male", "Model"] }
        if let i = g.firstIndex(of: "Secondary pose") {
            g.remove(at: i)
            g.insert("Secondary pose", at: (g.firstIndex(of: "Pose") ?? -1) + 1)
        }
        return g
    }

    /// the labels of one group of label_groups.txt (with its subgroups), in the file's order, counts
    /// from the catalog (a label no image has yet is left out)
    private func groupList(_ group: String) -> [CountedName] {
        let names = labelGroups.fileOrder.filter { $0 == group || $0.hasPrefix(group + " / ") }
            .flatMap { labelGroups.fileGroups[$0] ?? [] }
        let by = Dictionary(catalog.labels.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        // #90: every label of the group is listed, also with 0 images in this version (was left out,
        // so a group with nothing in V3 / V5 opened as an empty sheet)
        return names.compactMap { n in
            let k = n.lowercased()
            return seen.insert(k).inserted ? (by[k] ?? CountedName(name: n, count: 0)) : nil
        }
    }

    /// one label group as a facet chip; opens its checkbox sheet
    private func groupMenu(_ title: String, _ group: String) -> some View {
        let low = Set(groupList(group).map { $0.name.lowercased() })
        return Button { facetSheet = "label:" + group } label: {
            facet(title + " ▾", on: terms.contains { $0.kind == "label" && low.contains($0.value.lowercased()) })
        }
        .buttonStyle(.plain)
    }

    /// is this term one of a facet's own (not a NOT term; among = the facet's lowercased values, nil = whole kind)
    private func inFacet(_ t: SearchTerm, _ kind: String, _ among: Set<String>?) -> Bool {
        t.kind == kind && t.op != "not" && (among == nil || among!.contains(t.value.lowercased()))
    }

    private func selected(_ kind: String, _ among: Set<String>?) -> Set<String> {
        Set(terms.filter { inFacet($0, kind, among) }.map { $0.value.lowercased() })
    }

    /// Done on a facet sheet: its ticked rows replace that facet's terms, as ONE OR group at the end.
    private func setFacet(_ kind: String, _ among: Set<String>?, _ picks: [CountedName]) {
        let newIds = Set(picks.map { kind + ":" + $0.id })
        var out: [SearchTerm] = []
        var promote = false          // a group's first term was dropped: the next OR term leads the group
        for var t in terms {
            if inFacet(t, kind, among) || newIds.contains(t.id) {
                if t.op == "and" { promote = true }
                continue
            }
            if t.op != "not" {
                if promote && t.op == "or" { t.op = "and" }
                promote = false
            }
            out.append(t)
        }
        for (i, c) in picks.enumerated() {
            out.append(SearchTerm(kind: kind, value: c.id, op: i == 0 ? "and" : "or", title: kind == "label" ? nil : c.name))
        }
        terms = out
        fixFirst()
        rebuild()
    }

    /// the chip x: when the removed term led an OR group, the next term leads it instead
    private func removeTerm(_ i: Int) {
        guard i < terms.count else { return }
        let was = terms.remove(at: i)
        if was.op == "and", let j = terms[i...].firstIndex(where: { $0.op != "not" }), terms[j].op == "or" {
            terms[j].op = "and"
        }
        fixFirst()
        rebuild()
    }

    // brackets around an OR group in the term bar
    private func nextOp(_ i: Int) -> String? { terms[(i + 1)...].first { $0.op != "not" }?.op }
    private func opensGroup(_ i: Int) -> Bool { terms[i].op == "and" && nextOp(i) == "or" }
    private func closesGroup(_ i: Int) -> Bool { terms[i].op == "or" && nextOp(i) != "or" }
    private func groupMark(_ s: String) -> some View {
        Text(s).font(.system(size: 17, weight: .semibold)).foregroundColor(.green)
    }

    private func pickerMenu(_ title: String, _ list: [CountedName], _ kind: String) -> some View {
        Menu {
            ForEach(Array(list.prefix(40))) { c in
                Button("\(c.name)  \(c.count)") {
                    addTerm(SearchTerm(kind: kind, value: kind == "series" ? (c.key.isEmpty ? c.name : c.key) : c.name,
                                       op: "and", title: c.name))
                }
            }
        } label: { facet(title + " ▾", on: terms.contains { $0.kind == kind }) }
    }

    struct FacetKind: Identifiable { let id: String }

    /// a menu entry with a checkmark when it is the current choice
    private func pick(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if on { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private func facet(_ t: String, on: Bool) -> some View {
        Text(t).font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(on ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
            .foregroundColor(on ? .white : .primary)
    }

    private var resultBar: some View {
        HStack(spacing: 14) {
            Text(SearchTerm.text(terms).isEmpty ? "Favorites" : SearchTerm.text(terms))
                .font(.caption).foregroundColor(.secondary).lineLimit(1)
            Spacer()
            Button { pinOnSave = false; newName = ""; naming = true } label: { Label("Save", systemImage: "square.and.arrow.down") }
                .accessibilityIdentifier("search-save")
            Button { pinOnSave = true; newName = ""; naming = true } label: { Label("Pin", systemImage: "pin") }
                .accessibilityIdentifier("search-pin")
        }
        .font(.caption)
        .padding(.horizontal, 14).padding(.bottom, 4)
    }

    // MARK: suggestions while typing (all from memory, no server call per key)

    private func top(_ list: [CountedName], _ n: Int = 6) -> [CountedName] {
        Array(list.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(n))
    }

    private var mixHits: [MixItem] {
        Array(mixStore.items.filter {
            $0.id.localizedCaseInsensitiveContains(q) || ($0.name ?? "").localizedCaseInsensitiveContains(q)
        }.prefix(6))
    }

    /// #106: the typed text without a leading "note:"
    private var noteQuery: String {
        let t = q
        return t.lowercased().hasPrefix("note:") ? String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces) : t
    }

    private var looksLikeId: Bool {
        let t = q.uppercased()
        return t.count == 6 && t.allSatisfy { $0.isLetter || $0.isNumber } && t.contains(where: { $0.isNumber })
    }

    @ViewBuilder
    private var suggestions: some View {
        Section {
            Text(typedOp == "not" ? "Adds as NOT" : (typedOp == "or" ? "Adds as OR" : "Tip: start with - for NOT, | for OR"))
                .font(.caption).foregroundColor(.secondary)
            sugRow("doc.text.magnifyingglass", "Filename contains " + q, "name") {
                addTerm(SearchTerm(kind: "name", value: q, op: typedOp, title: "name: " + q))
            }
        }
        let tags = top(catalog.labels)
        if !tags.isEmpty {
            Section("Pose and labels") {
                ForEach(tags) { t in sugRow("tag", t.name, t.count.formatted()) { addTerm(SearchTerm(kind: "label", value: t.name, op: typedOp)) } }
            }
        }
        let chars = top(catalog.chars)
        if !chars.isEmpty {
            Section("Characters") {
                ForEach(chars) { c in sugRow("person", c.name, c.count.formatted()) { addTerm(SearchTerm(kind: "char", value: c.name, op: typedOp)) } }
            }
        }
        let series = top(catalog.series)
        if !series.isEmpty {
            Section("Series") {
                ForEach(series) { s in
                    sugRow("books.vertical", s.name, s.count.formatted()) {
                        addTerm(SearchTerm(kind: "series", value: s.key.isEmpty ? s.name : s.key, op: typedOp, title: s.name))
                    }
                }
            }
        }
        if !mixHits.isEmpty {
            Section("Mixes") {
                ForEach(mixHits) { m in
                    sugRow("paintpalette", m.name ?? m.id, m.count.formatted()) {
                        addTerm(SearchTerm(kind: "mix", value: m.id, op: typedOp, title: m.name ?? m.id))
                    }
                }
            }
        }
        let albums = top(catalog.albums, 4)
        if !albums.isEmpty {
            Section("Open album") {
                ForEach(albums) { a in sugRow("rectangle.stack", a.name, a.count.formatted()) { open(Source(kind: .album, name: a.name, v3: v3, v5: v5 ? true : nil, col: col)) } }
            }
        }
        Section("Other searches") {
            sugRow("number", "Hash contains " + q, "") { open(global { $0.hashq = q }) }
            // #106: "note:" or any text = images whose note contains it
            sugRow("note.text", "Note contains " + noteQuery, "") {
                let nq = noteQuery
                Task { @MainActor in
                    let ps = (try? await NotesAPI.paths(nq, contains: true)) ?? []
                    open(Source(kind: .paths, name: "Note: " + nq, paths: ps))
                }
            }
            if looksLikeId {
                sugRow("number", "Prompt id " + q.uppercased(), "") { open(global { $0.pids = [q.uppercased()] }) }
                sugRow("number", "Mix id " + q.uppercased(), "") { open(Source(kind: .mix, name: q.uppercased())) }
            }
            Button { Task { await searchPrompts() } } label: {
                HStack {
                    Text("Prompt chunks and body profiles").foregroundColor(.secondary)
                    Text(q).fontWeight(.semibold)
                    Spacer()
                    if promptBusy { ProgressView() }
                }
            }
            .buttonStyle(.plain)
        }
        if !promptHits.isEmpty {
            Section("Prompt text (tap to copy)") {
                ForEach(promptHits, id: \.self) { h in
                    Button { Clip.copy(h) } label: { Text(h).font(.footnote).lineLimit(4) }.buttonStyle(.plain)
                }
            }
        }
    }

    private func sugRow(_ icon: String, _ title: String, _ trail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundColor(.secondary).frame(width: 20)
                Text(title).lineLimit(2)
                Spacer()
                if !trail.isEmpty { Text(trail).font(.footnote).foregroundColor(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: nothing typed, nothing picked: pinned, saved, recent, bookmarks

    @ViewBuilder
    private var emptyState: some View {
        Section {
            Button { open(Source(kind: .global, name: "", v3: v3, v5: v5 ? true : nil, col: col)) } label: {
                Label(v3 ? "Browse all V3 albums" : "Browse all albums", systemImage: "globe")
            }
            // #106: images by note (free text, not labels)
            NavigationLink { NotesSearchList { s in open(s) } } label: { Label("Notes", systemImage: "note.text") }
                .accessibilityIdentifier("search-notes")
        }
        if !saved.items.isEmpty {
            Section("Saved searches") {
                ForEach(saved.items) { s in
                    Button { load(s) } label: {
                        Label(s.name, systemImage: s.pinned ? "pin.fill" : "magnifyingglass")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if !recents.items.isEmpty {
            Section {
                ForEach(recents.entries.prefix(15), id: \.self) { e in
                    Button { path.append(e.source) } label: {
                        HStack {
                            Label(e.source.filter.exprText ?? e.source.title, systemImage: "clock").lineLimit(2)
                            Spacer()
                            if e.count > 1 { Text("\(e.count)x").font(.caption).foregroundColor(.secondary) }
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button { showHistory = true } label: { Label("All search history", systemImage: "clock.arrow.circlepath") }
                    .accessibilityIdentifier("search-history")
                Button("Clear recent searches", role: .destructive) { recents.clear() }
            } header: { Text("Recent") }
        }
        if !bookmarks.items.isEmpty {
            Section("Bookmarks") {
                ForEach(bookmarks.items, id: \.self) { s in
                    Button { path.append(s) } label: { Label(bookmarks.name(s), systemImage: "bookmark").lineLimit(2) }.buttonStyle(.plain)
                }
            }
        }
        if catalog.loading { Section { ProgressView() } }
    }

    // MARK: live typing (#90)

    /// 0.4 s after the last key: the typed text becomes a provisional term and the grid follows it.
    /// An exact label / character / series name is that term; anything else = filename contains.
    private func liveTick() async {
        guard liveTyping else { return }
        if q.isEmpty {
            if liveTerm != nil { liveTerm = nil; rebuild() }
            return
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        if Task.isCancelled || q.isEmpty { return }
        let t = liveResolve(q)
        if t != liveTerm { liveTerm = t; rebuild() }
    }

    private func liveResolve(_ text: String) -> SearchTerm {
        let low = text.lowercased()
        if let l = catalog.labels.first(where: { $0.name.lowercased() == low }) {
            return SearchTerm(kind: "label", value: l.name, op: typedOp)
        }
        if let c = catalog.chars.first(where: { $0.name.lowercased() == low }) {
            return SearchTerm(kind: "char", value: c.name, op: typedOp)
        }
        if let s = catalog.series.first(where: { $0.name.lowercased() == low || $0.key.lowercased() == low }) {
            return SearchTerm(kind: "series", value: s.key.isEmpty ? s.name : s.key, op: typedOp, title: s.name)
        }
        return SearchTerm(kind: "name", value: text, op: typedOp, title: "name: " + text)
    }

    /// live typing: what the grid shows now, plus the best matches to tap (each adds that term)
    private var liveStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let t = liveTerm {
                    Text("Showing: " + t.display).font(.caption.weight(.semibold))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .overlay(Capsule().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [3])))
                        .accessibilityIdentifier("search-live-term")
                }
                ForEach(top(catalog.chars, 3)) { c in liveChip("person", c.name) { addTerm(SearchTerm(kind: "char", value: c.name, op: typedOp)) } }
                ForEach(top(catalog.labels, 3)) { l in liveChip("tag", l.name) { addTerm(SearchTerm(kind: "label", value: l.name, op: typedOp)) } }
                ForEach(top(catalog.series, 2)) { s in
                    liveChip("books.vertical", s.name) {
                        addTerm(SearchTerm(kind: "series", value: s.key.isEmpty ? s.name : s.key, op: typedOp, title: s.name))
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
    }

    private func liveChip(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.caption).lineLimit(1)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Color.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: actions

    private func chipColor(_ t: SearchTerm) -> Color {
        t.op == "not" ? .red : (t.op == "or" ? .green : .blue)
    }

    private func addTerm(_ t: SearchTerm) {
        var t = t
        if terms.isEmpty && t.op == "or" { t.op = "and" }
        terms.removeAll { $0.id == t.id }
        terms.append(t)
        pullToKind(terms.count - 1)
        query = ""
        promptHits = []
        focused = false
        fixFirst()
        rebuild()
    }

    private func cycleOp(_ i: Int) {
        let order = i == 0 ? ["and", "not"] : ["and", "or", "not"]
        let cur = order.firstIndex(of: terms[i].op) ?? 0
        setOp(i, order[(cur + 1) % order.count])
    }

    private func setOp(_ i: Int, _ op: String) {
        guard i < terms.count else { return }
        terms[i].op = op
        pullToKind(i)
        fixFirst()
        rebuild()
    }

    /// #85: OR joins terms of its own kind. "char A, mix, char B" with B set to OR used to be sent as
    /// A AND (mix OR B), which is just A + the mix; B now moves next to A: (A OR B) AND mix.
    /// Only when the term before it is another kind and an earlier term of its kind exists.
    private func pullToKind(_ i: Int) {
        guard i > 0, i < terms.count, terms[i].op == "or",
              let prev = terms[..<i].lastIndex(where: { $0.op != "not" }), terms[prev].kind != terms[i].kind,
              let j = terms[..<i].lastIndex(where: { $0.op != "not" && $0.kind == terms[i].kind }) else { return }
        let t = terms.remove(at: i)
        var k = j + 1
        while k < terms.count, terms[k].op == "or" { k += 1 }      // after the rest of that OR group
        terms.insert(t, at: k)
    }

    /// the first term can only be AND or NOT
    private func fixFirst() {
        if let f = terms.first, f.op == "or" { terms[0].op = "and" }
    }

    /// New grid only when the terms change (never per keystroke).
    private func rebuild() {
        var f = FilterState()
        f.fav = fav
        // #90 live typing: the typed text's term goes in too, without being added to the terms
        var all = terms
        let provisional = liveTyping && !q.isEmpty && liveTerm != nil
        if provisional, let t = liveTerm { all.append(t) }
        f.expr = SearchTerm.exprJSON(all)
        f.exprText = all.isEmpty ? nil : SearchTerm.text(all)
        f.searchScope = scope.isEmpty ? nil : scope
        f.groupBy = groupBy.isEmpty ? nil : groupBy
        let s = Source(kind: .global, name: "", v3: v3, v5: v5 ? true : nil, col: col, filter: f)
        if s != live {
            live = s
            if (!terms.isEmpty || fav) && !provisional { recents.add(s) }
        }
    }

    private func load(_ s: SavedSearch) {
        terms = s.terms
        v3 = s.v3
        v5 = s.v5 ?? false
        col = s.col
        fav = s.fav
        scope = s.scope ?? ""
        groupBy = s.groupBy ?? ""
        query = ""
        rebuild()
    }

    private func global(_ edit: (inout FilterState) -> Void) -> Source {
        var f = FilterState()
        f.searchScope = scope.isEmpty ? nil : scope
        edit(&f)
        return Source(kind: .global, name: "", v3: v3, v5: v5 ? true : nil, col: col, filter: f)
    }

    private func open(_ s: Source) {
        focused = false
        recents.add(s)
        path.append(s)
    }

    private func searchPrompts() async {
        promptBusy = true
        defer { promptBusy = false }
        guard let any = try? await API.getAny("/promptsearch", ["q": q, "limit": "30"]),
              let d = any as? [String: Any], let hits = d["hits"] as? [[String: Any]] else {
            promptHits = ["No prompt text found"]
            return
        }
        let texts = hits.compactMap { h -> String? in
            let strings = h.values.compactMap { $0 as? String }.filter { !$0.isEmpty }
            return strings.max(by: { $0.count < $1.count })
        }
        var seen = Set<String>()
        promptHits = texts.filter { seen.insert($0).inserted }
        if promptHits.isEmpty { promptHits = ["No prompt text found"] }
    }
}

// MARK: - Saved sheet: pinned + saved searches + bookmarks

struct SavedSheet: View {
    let onSearch: (SavedSearch) -> Void
    let onBookmark: (Source) -> Void
    @ObservedObject private var store = SavedSearchStore.shared
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @State private var tab = 0
    @State private var renaming: SavedSearch?
    @State private var newName = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Picker("Show", selection: $tab) {
                    Text("All").tag(0)
                    Text("Searches").tag(1)
                    Text("Bookmarks").tag(2)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                if tab != 2 {
                    let pins = store.items.filter { $0.pinned }
                    if !pins.isEmpty { Section("Pinned") { ForEach(pins) { searchRow($0) } } }
                    let rest = store.items.filter { !$0.pinned }
                    Section("Saved searches") {
                        if rest.isEmpty && pins.isEmpty {
                            Text("Pick some terms in Search, then tap Save or Pin.").font(.footnote).foregroundColor(.secondary)
                        }
                        ForEach(rest) { searchRow($0) }
                    }
                }
                if tab != 1 {
                    Section("Bookmarks") {
                        if bookmarks.items.isEmpty {
                            Text("No bookmarks yet.").font(.footnote).foregroundColor(.secondary)
                        }
                        ForEach(bookmarks.items, id: \.self) { b in
                            Button { onBookmark(b) } label: {
                                Label(bookmarks.name(b), systemImage: "bookmark").lineLimit(2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Saved")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") { if let r = renaming { store.rename(r.id, newName) }; renaming = nil }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }

    private func searchRow(_ s: SavedSearch) -> some View {
        Button { onSearch(s) } label: {
            HStack {
                Image(systemName: s.pinned ? "pin.fill" : "magnifyingglass").foregroundColor(s.pinned ? .orange : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).lineLimit(1)
                    Text((s.v3 ? "V3 · " : "") + SearchTerm.text(s.terms) + (s.fav ? " · favs" : ""))
                        .font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button(role: .destructive) { store.remove(s.id) } label: { Label("Delete", systemImage: "trash") }
            Button { store.togglePin(s.id) } label: { Label(s.pinned ? "Unpin" : "Pin", systemImage: "pin") }.tint(.orange)
        }
        .contextMenu {
            Button { newName = s.name; renaming = s } label: { Label("Rename", systemImage: "pencil") }
            Button { store.togglePin(s.id) } label: { Label(s.pinned ? "Unpin" : "Pin", systemImage: "pin") }
            Button(role: .destructive) { store.remove(s.id) } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
