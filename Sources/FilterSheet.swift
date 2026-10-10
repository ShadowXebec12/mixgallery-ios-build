import SwiftUI

/// The web gallery's Filters panel: tags (include / exclude, pose vs meta labels), characters, series,
/// mixes, chunks, styles, dates, favorites-only and sort.
struct FilterSheet: View {
    let source: Source
    let onApply: (Source) -> Void

    @State private var draft: FilterState
    @State private var facets = FacetsResponse()
    @State private var seg = 0
    @State private var query = ""
    @State private var loading = true
    @State private var err: String?
    @StateObject private var catalog = LabelCatalog.shared
    @StateObject private var mixStore = MixStore.shared
    @Environment(\.dismiss) private var dismiss

    private let segs = ["Tags", "Characters", "Series", "Mixes", "Chunks", "Styles", "Dates", "Sort"]

    private static let sorts: [(key: String, title: String)] = [
        ("", "Default"), ("date:desc", "Newest first"), ("date:asc", "Oldest first"),
        ("rating:desc", "Rating"), ("pid", "Prompt id"), ("t3", "Similar prompts"), ("mix", "Mix"),
        ("poselabel", "Pose label"), ("metalabel", "Meta label"), ("name", "Name"), ("seed", "Seed"),
    ]

    init(source: Source, onApply: @escaping (Source) -> Void) {
        self.source = source
        self.onApply = onApply
        _draft = State(initialValue: source.filter)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Toggle("Favorites only", isOn: $draft.fav)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .accessibilityIdentifier("filter-fav")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<segs.count, id: \.self) { i in
                            Button { seg = i; query = "" } label: {
                                Text(segs[i] + badge(i))
                                    .font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(seg == i ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.1), in: Capsule())
                                    .foregroundColor(seg == i ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 6)

                if let e = err {
                    Text(e).font(.footnote).foregroundColor(.secondary).padding(.horizontal, 16)
                }

                List { content }
                    .listStyle(.plain)
            }
            .searchable(text: $query, prompt: "Filter this list")
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    Button("Clear all") { draft = FilterState() }
                        .accessibilityIdentifier("filter-clear")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply" + (draft.activeCount > 0 ? " (\(draft.activeCount))" : "")) {
                        var s = source
                        s.filter = draft
                        onApply(s)
                        dismiss()
                    }
                    .accessibilityIdentifier("filter-apply")
                }
            }
        }
        .task {
            await catalog.load(v3: source.v3)
            await mixStore.load()
            do { facets = try await fetchFacets(source) } catch { err = "Counts: " + error.localizedDescription }
            loading = false
        }
    }

    // MARK: segments

    @ViewBuilder
    private var content: some View {
        switch seg {
        case 0: tagsContent
        case 1: multiList(facets.chars, \.chars)
        case 2: multiList(facets.series, \.series)
        case 3: mixList
        case 4: multiList(facets.chunks, \.chunks)
        case 5: multiList(facets.styles, \.styles)
        case 6: datesContent
        default: sortContent
        }
    }

    private func badge(_ i: Int) -> String {
        let n: Int
        switch i {
        case 0: n = draft.include.count + draft.exclude.count
        case 1: n = draft.chars.count
        case 2: n = draft.series.count
        case 3: n = draft.mixes.count
        case 4: n = draft.chunks.count
        case 5: n = draft.styles.count
        case 6: n = (draft.dateFrom.isEmpty ? 0 : 1) + (draft.dateTo.isEmpty ? 0 : 1)
        default: n = draft.sort.isEmpty ? 0 : 1
        }
        return n > 0 ? " \(n)" : ""
    }

    // MARK: tags (tri-state, split into pose labels and meta labels)

    private var tagNames: [(String, Int)] {
        var counts = facets.labels
        if counts.isEmpty { for n in catalog.names { counts[n] = 0 } }
        // selected tags always stay visible even if the current facets no longer count them
        for n in draft.include + draft.exclude where counts[n] == nil { counts[n] = 0 }
        let styleSet = Set(facets.styles.keys)
        let all = counts.filter { !styleSet.contains($0.key) }
        let q = query.trimmingCharacters(in: .whitespaces)
        let filtered = q.isEmpty ? all : all.filter { $0.key.localizedCaseInsensitiveContains(q) }
        return filtered.map { ($0.key, $0.value) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }

    @ViewBuilder
    private var tagsContent: some View {
        let tags = tagNames
        let pose = tags.filter { !catalog.isMeta($0.0) }
        let meta = tags.filter { catalog.isMeta($0.0) }
        if loading && tags.isEmpty {
            ProgressView()
        }
        if !pose.isEmpty {
            Section("Pose labels (tap: include, again: exclude)") {
                ForEach(pose, id: \.0) { t in tagRow(t.0, t.1) }
            }
        }
        if !meta.isEmpty {
            Section("Meta labels (tap: include, again: exclude)") {
                ForEach(meta, id: \.0) { t in tagRow(t.0, t.1) }
            }
        }
        if !loading && tags.isEmpty {
            Text("No tags for this view").foregroundColor(.secondary)
        }
    }

    private func tagState(_ n: String) -> Int {
        draft.include.contains(n) ? 1 : (draft.exclude.contains(n) ? 2 : 0)
    }

    private func tagRow(_ n: String, _ count: Int) -> some View {
        let st = tagState(n)
        return Button {
            switch st {
            case 0: draft.include.append(n)
            case 1: draft.include.removeAll { $0 == n }; draft.exclude.append(n)
            default: draft.exclude.removeAll { $0 == n }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: st == 1 ? "checkmark.circle.fill" : (st == 2 ? "minus.circle.fill" : "circle"))
                    .foregroundColor(st == 1 ? .green : (st == 2 ? .red : .secondary))
                Text(n).strikethrough(st == 2)
                Spacer()
                if count > 0 { Text(count.formatted()).font(.footnote).foregroundColor(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tag-" + n)
    }

    // MARK: single-select lists (characters, series, chunks, styles, mixes)

    private func multiList(_ counts: [String: Int], _ kp: WritableKeyPath<FilterState, [String]>) -> some View {
        var map = counts
        for n in draft[keyPath: kp] where map[n] == nil { map[n] = 0 }
        let q = query.trimmingCharacters(in: .whitespaces)
        let rows = map.filter { q.isEmpty || $0.key.localizedCaseInsensitiveContains(q) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        return Group {
            if rows.isEmpty {
                Text(loading ? "Loading..." : "Nothing here for this view").foregroundColor(.secondary)
            }
            ForEach(Array(rows.prefix(500)), id: \.key) { r in
                Button {
                    if let i = draft[keyPath: kp].firstIndex(of: r.key) { draft[keyPath: kp].remove(at: i) }
                    else { draft[keyPath: kp].append(r.key) }
                } label: {
                    HStack {
                        Image(systemName: draft[keyPath: kp].contains(r.key) ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(draft[keyPath: kp].contains(r.key) ? .green : .secondary)
                        Text(r.key)
                        Spacer()
                        if r.value > 0 { Text(r.value.formatted()).font(.footnote).foregroundColor(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var mixRows: [(id: String, count: Int, name: String)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        var ids = facets.mixes
        for m in draft.mixes where ids[m] == nil { ids[m] = 0 }
        return ids.map { (id: $0.key, count: $0.value, name: mixStore.title(for: $0.key)) }
            .filter { q.isEmpty || $0.id.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    @ViewBuilder
    private var mixList: some View {
        let rows = mixRows
        if rows.isEmpty { Text(loading ? "Loading..." : "No mixes for this view").foregroundColor(.secondary) }
        ForEach(Array(rows.prefix(400)), id: \.id) { r in
            Button {
                if let i = draft.mixes.firstIndex(of: r.id) { draft.mixes.remove(at: i) } else { draft.mixes.append(r.id) }
            } label: {
                HStack {
                    Image(systemName: draft.mixes.contains(r.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(draft.mixes.contains(r.id) ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).lineLimit(2)
                        if r.name != r.id { Text(r.id).font(.caption2).foregroundColor(.secondary) }
                    }
                    Spacer()
                    if r.count > 0 { Text(r.count.formatted()).font(.footnote).foregroundColor(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: dates and sort

    @ViewBuilder
    private var datesContent: some View {
        Section("From (YYYY-MM-DD)") {
            TextField("2026-01-01", text: $draft.dateFrom)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled(true)
                .accessibilityIdentifier("filter-date-from")
        }
        Section("To (YYYY-MM-DD)") {
            TextField("2026-12-31", text: $draft.dateTo)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled(true)
                .accessibilityIdentifier("filter-date-to")
        }
        if !draft.dateFrom.isEmpty || !draft.dateTo.isEmpty {
            Button("Clear dates") { draft.dateFrom = ""; draft.dateTo = "" }
        }
    }

    @ViewBuilder
    private var sortContent: some View {
        ForEach(Self.sorts, id: \.key) { s in
            Button { draft.sort = s.key } label: {
                HStack {
                    Text(s.title)
                    Spacer()
                    if draft.sort == s.key { Image(systemName: "checkmark").foregroundColor(.accentColor) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
