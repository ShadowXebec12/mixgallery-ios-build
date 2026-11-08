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
    @Published var loading = false
    private var loadedV3: Bool? = nil

    func load(v3: Bool) async {
        if loadedV3 == v3 || loading { return }
        loading = true
        defer { loading = false }

        if let poses = try? await API.get([Pose].self, v3 ? "/v3poses" : "/poses") {
            albums = poses.map { CountedName(name: $0.pose, count: $0.count) }
        }
        if let r = try? await API.get(LabelsResponse.self, v3 ? "/v3labels" : "/labels", ["counts": "1"]) {
            let counts = r.counts ?? [:]
            var names = Set(r.all)
            for k in counts.keys { names.insert(k) }
            labels = names.map { CountedName(name: $0, count: counts[$0] ?? 0) }.sorted { $0.count > $1.count }
        }
        if let any = try? await API.getAny(v3 ? "/v3chars" : "/chars"), let d = any as? [String: Any] {
            let counts = (d["counts"] as? [String: Any]) ?? [:]
            let all = (d["all"] as? [String]) ?? Array(counts.keys)
            chars = all.map { CountedName(name: $0, count: (counts[$0] as? Int) ?? 0) }.sorted { $0.count > $1.count }
        }
        if !v3, let any = try? await API.getAny("/series"), let d = any as? [String: Any] {
            let all = (d["all"] as? [String: Any]) ?? [:]
            let counts = (d["counts"] as? [String: Any]) ?? [:]
            series = all.map { k, v in
                let label = ((v as? [String: Any])?["label"] as? String) ?? k
                return CountedName(name: label, count: (counts[k] as? Int) ?? 0, key: k)
            }.sorted { $0.count > $1.count }
        } else if v3 {
            series = []
        }
        loadedV3 = v3
    }
}

// MARK: - Recent searches

@MainActor
final class RecentSearches: ObservableObject {
    static let shared = RecentSearches()
    private static let key = "recent_searches"
    @Published private(set) var items: [Source] = []

    init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let a = try? JSONDecoder().decode([Source].self, from: d) {
            items = a
        } else {
            items = []
        }
    }

    func add(_ s: Source) {
        items.removeAll { $0 == s }
        items.insert(s, at: 0)
        items = Array(items.prefix(15))
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: Self.key) }
    }

    func clear() {
        items = []
        UserDefaults.standard.removeObject(forKey: Self.key)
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
        var out = ""
        for (i, t) in terms.enumerated() {
            if i > 0 { out += t.op == "or" ? " OR " : (t.op == "not" ? " NOT " : " AND ") }
            else if t.op == "not" { out += "NOT " }
            out += t.display
        }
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
}

@MainActor
final class SavedSearchStore: ObservableObject {
    static let shared = SavedSearchStore()
    private static let key = "saved_searches"
    @Published private(set) var items: [SavedSearch] = []

    init() {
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
    @State private var fav = false
    @State private var terms: [SearchTerm] = []
    @State private var live: Source = Source(kind: .global, name: "")
    @State private var path: [Source] = []
    @State private var promptHits: [String] = []
    @State private var promptBusy = false
    @State private var showSaved = false
    @State private var naming = false
    @State private var newName = ""
    @State private var pinOnSave = false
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
                facetRow
                if !q.isEmpty {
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
            .navigationDestination(for: Source.self) { s in PushedSource(source: s) }
        }
        .sheet(isPresented: $showSaved) {
            SavedSheet(onSearch: { s in load(s); showSaved = false },
                       onBookmark: { b in showSaved = false; path.append(b) })
        }
        .alert("Name this search", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") {
                saved.add(SavedSearch(name: newName.isEmpty ? SearchTerm.text(terms) : newName,
                                      terms: terms, v3: v3, v5: v5, fav: fav, pinned: pinOnSave))
            }
            Button("Cancel", role: .cancel) {}
        }
        .task {
            await catalog.load(v3: v3)
            await mixStore.load()
        }
        .onChange(of: v3) { now in Task { await catalog.load(v3: now) }; rebuild() }
        .onChange(of: v5) { _ in rebuild() }
        .onChange(of: fav) { _ in rebuild() }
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
                    Button { terms.remove(at: i); fixFirst(); rebuild() } label: {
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
                }
                TextField(terms.isEmpty ? "Search all albums" : "Add...", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { if !q.isEmpty { addTerm(SearchTerm(kind: "name", value: q, op: typedOp, title: "name: " + q)) } }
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Menu {
                    Button("4.5") { v5 = false; v3 = false }
                    Button("V5") { v5 = true; v3 = true }
                    Button("V3") { v5 = false; v3 = true }
                } label: { facet(v5 ? "V5 ▾" : (v3 ? "V3 ▾" : "4.5 ▾"), on: true) }
                pickerMenu("Character", catalog.chars, "char")
                pickerMenu("Series", catalog.series, "series")
                pickerMenu("Pose", catalog.labels, "label")
                Menu {
                    ForEach(Array(mixStore.items.sorted { $0.count > $1.count }.prefix(40))) { m in
                        Button("\(m.name ?? m.id)  \(m.count)") { addTerm(SearchTerm(kind: "mix", value: m.id, op: "and", title: m.name ?? m.id)) }
                    }
                } label: { facet("Mix ▾", on: terms.contains { $0.kind == "mix" }) }
                Button { fav.toggle() } label: { facet(fav ? "♥ Favorites" : "♡ Favorites", on: fav) }
                    .buttonStyle(.plain)
                ForEach(saved.pinned) { p in
                    Button { load(p) } label: {
                        Label(p.name, systemImage: "pin.fill").font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.orange.opacity(0.22), in: Capsule())
                            .foregroundColor(.orange)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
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
                ForEach(albums) { a in sugRow("rectangle.stack", a.name, a.count.formatted()) { open(Source(kind: .album, name: a.name, v3: v3, v5: v5 ? true : nil)) } }
            }
        }
        Section("Other searches") {
            sugRow("number", "Hash contains " + q, "") { open(global { $0.hashq = q }) }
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
            Button { open(Source(kind: .global, name: "", v3: v3, v5: v5 ? true : nil)) } label: {
                Label(v3 ? "Browse all V3 albums" : "Browse all albums", systemImage: "globe")
            }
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
                ForEach(recents.items, id: \.self) { s in
                    Button { path.append(s) } label: { Label(s.title, systemImage: "clock").lineLimit(2) }.buttonStyle(.plain)
                }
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

    // MARK: actions

    private func chipColor(_ t: SearchTerm) -> Color {
        t.op == "not" ? .red : (t.op == "or" ? .green : .blue)
    }

    private func addTerm(_ t: SearchTerm) {
        var t = t
        if terms.isEmpty && t.op == "or" { t.op = "and" }
        terms.removeAll { $0.id == t.id }
        terms.append(t)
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
        fixFirst()
        rebuild()
    }

    /// the first term can only be AND or NOT
    private func fixFirst() {
        if let f = terms.first, f.op == "or" { terms[0].op = "and" }
    }

    /// New grid only when the terms change (never per keystroke).
    private func rebuild() {
        var f = FilterState()
        f.fav = fav
        f.expr = SearchTerm.exprJSON(terms)
        f.exprText = terms.isEmpty ? nil : SearchTerm.text(terms)
        let s = Source(kind: .global, name: "", v3: v3, v5: v5 ? true : nil, filter: f)
        if s != live { live = s }
    }

    private func load(_ s: SavedSearch) {
        terms = s.terms
        v3 = s.v3
        v5 = s.v5 ?? false
        fav = s.fav
        query = ""
        rebuild()
    }

    private func global(_ edit: (inout FilterState) -> Void) -> Source {
        var f = FilterState()
        edit(&f)
        return Source(kind: .global, name: "", v3: v3, v5: v5 ? true : nil, filter: f)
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
