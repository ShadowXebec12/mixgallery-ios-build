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

// MARK: - The Search tab: one box that searches every album

struct SearchTab: View {
    @State private var query = ""
    @State private var v3 = false
    @State private var path: [Source] = []
    @State private var promptHits: [String] = []
    @State private var promptBusy = false
    @ObservedObject private var catalog = SearchCatalog.shared
    @ObservedObject private var mixStore = MixStore.shared
    @ObservedObject private var recents = RecentSearches.shared
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @FocusState private var focused: Bool

    private var q: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func top(_ list: [CountedName], _ n: Int = 8) -> [CountedName] {
        guard !q.isEmpty else { return [] }
        return Array(list.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(n))
    }

    private var mixHits: [MixItem] {
        guard !q.isEmpty else { return [] }
        return Array(mixStore.items.filter {
            $0.id.localizedCaseInsensitiveContains(q) || ($0.name ?? "").localizedCaseInsensitiveContains(q)
        }.prefix(8))
    }

    /// A bare id like PHXXC0 / U0UGJK: offer prompt-id and mix-id searches.
    private var looksLikeId: Bool {
        let t = q.uppercased()
        return t.count == 6 && t.allSatisfy { $0.isLetter || $0.isNumber } && t.contains(where: { $0.isNumber })
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                        TextField("Search all albums", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .focused($focused)
                            .submitLabel(.search)
                            .onSubmit { if !q.isEmpty { open(global { $0.nameq = q }) } }
                            .accessibilityIdentifier("search-field")
                        if !query.isEmpty {
                            Button { query = ""; promptHits = [] } label: {
                                Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Picker("Version", selection: $v3) {
                        Text("4.5 / V5").tag(false)
                        Text("V3").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                if q.isEmpty {
                    emptyState
                } else {
                    results
                }
            }
            .navigationTitle("Search")
            .navigationDestination(for: Source.self) { s in PushedSource(source: s) }
        }
        .task {
            await catalog.load(v3: v3)
            await mixStore.load()
        }
        .onChange(of: v3) { now in Task { await catalog.load(v3: now) } }
    }

    // MARK: sections

    @ViewBuilder
    private var emptyState: some View {
        Section {
            Button { open(Source(kind: .global, name: "", v3: v3)) } label: {
                Label(v3 ? "Browse all V3 albums" : "Browse all albums", systemImage: "globe")
            }
            Button { open(global { $0.fav = true }) } label: { Label("All favorites", systemImage: "heart") }
        }
        if !recents.items.isEmpty {
            Section {
                ForEach(recents.items, id: \.self) { s in
                    Button { path.append(s) } label: { sourceRow(s, "clock") }.buttonStyle(.plain)
                }
                Button("Clear recent searches", role: .destructive) { recents.clear() }
            } header: { Text("Recent") }
        }
        if !bookmarks.items.isEmpty {
            Section("Bookmarks") {
                ForEach(bookmarks.items, id: \.self) { s in
                    Button { path.append(s) } label: { sourceRow(s, "bookmark") }.buttonStyle(.plain)
                }
            }
        }
        if catalog.loading { Section { ProgressView() } }
    }

    @ViewBuilder
    private var results: some View {
        Section("Search all albums for") {
            actionRow("Filename contains", q, "search-name") { open(global { $0.nameq = q }) }
            actionRow("Hash contains", q, "search-hash") { open(global { $0.hashq = q }) }
            if looksLikeId {
                actionRow("Prompt id", q.uppercased(), "search-pid") { open(global { $0.pids = [q.uppercased()] }) }
                actionRow("Mix id", q.uppercased(), "search-mixid") { open(Source(kind: .mix, name: q.uppercased())) }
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

        let chars = top(catalog.chars)
        if !chars.isEmpty {
            Section("Characters") {
                ForEach(chars) { c in
                    countRow(c.name, c.count, "search-char-" + c.name) { open(global { $0.chars = [c.name] }) }
                }
            }
        }
        let tags = top(catalog.labels)
        if !tags.isEmpty {
            Section("Tags") {
                ForEach(tags) { t in
                    countRow(t.name, t.count, "search-tag-" + t.name) { open(Source(kind: .label, name: t.name, v3: v3)) }
                }
            }
        }
        let series = top(catalog.series)
        if !series.isEmpty {
            Section("Series") {
                ForEach(series) { s in
                    countRow(s.name, s.count, "search-series-" + s.key) { open(global { $0.series = [s.key] }) }
                }
            }
        }
        if !mixHits.isEmpty {
            Section("Mixes") {
                ForEach(mixHits) { m in
                    Button { open(Source(kind: .mix, name: m.id)) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.name ?? m.id).lineLimit(2)
                                Text(m.id).font(.caption2).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(m.count.formatted()).font(.footnote).foregroundColor(.secondary)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        let albums = top(catalog.albums)
        if !albums.isEmpty {
            Section("Albums") {
                ForEach(albums) { a in
                    countRow(a.name, a.count, "search-album-" + a.name) { open(Source(kind: .album, name: a.name, v3: v3)) }
                }
            }
        }
    }

    // MARK: rows and actions

    private func sourceRow(_ s: Source, _ symbol: String) -> some View {
        HStack {
            Image(systemName: symbol).foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).lineLimit(2)
                if s.kind != .global, !s.filter.summary.isEmpty {
                    Text(s.filter.summary).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private func actionRow(_ label: String, _ value: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundColor(.secondary)
                Text(value).fontWeight(.semibold)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func countRow(_ name: String, _ count: Int, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).lineLimit(2)
                Spacer()
                if count > 0 { Text(count.formatted()).font(.footnote).foregroundColor(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func global(_ edit: (inout FilterState) -> Void) -> Source {
        var f = FilterState()
        edit(&f)
        return Source(kind: .global, name: "", v3: v3, filter: f)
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
        // each hit is a chunk or a body profile: show its longest text field
        let texts = hits.compactMap { h -> String? in
            let strings = h.values.compactMap { $0 as? String }.filter { !$0.isEmpty }
            return strings.max(by: { $0.count < $1.count })
        }
        var seen = Set<String>()
        promptHits = texts.filter { seen.insert($0).inserted }
        if promptHits.isEmpty { promptHits = ["No prompt text found"] }
    }
}
