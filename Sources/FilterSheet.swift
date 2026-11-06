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

    // sorting is not in here: it has its own button at the top right of the grid
    private let segs = ["Tags", "Characters", "Series", "Mixes", "Chunks", "Styles", "Quick tags", "Text", "Dates",
                        "Inpaint", "Framing", "Male", "Body", "Scene"]
    @ObservedObject private var groups = LabelGroups.shared
    @ObservedObject private var hideStore = ExcludePresetStore.shared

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
                Toggle("Untagged only (images leave the grid once labeled)", isOn: $draft.untagged)
                    .padding(.horizontal, 16).padding(.bottom, 8)
                    .accessibilityIdentifier("filter-untagged")

                // How several picked labels combine. Only meaningful past the first one.
                HStack {
                    Text("Match").foregroundColor(.secondary)
                    Picker("Match", selection: $draft.labelOr) {
                        Text("All (AND)").tag(false)
                        Text("Any (OR)").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("filter-label-mode")
                }
                .font(.footnote)
                .padding(.horizontal, 16).padding(.bottom, 8)
                .disabled(draft.include.count < 2)
                .opacity(draft.include.count < 2 ? 0.45 : 1)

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
                    Button("Clear all") {
                        let sort = draft.sort          // the sort belongs to the sort button, keep it
                        draft = FilterState()
                        draft.sort = sort
                    }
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
            await groups.load()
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
        case 6: quickTagContent
        case 7: textContent
        case 8: datesContent
        default: sectionContent(segs[seg])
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
        case 6: n = draft.qt.count + draft.qtExclude.count
        case 7: n = draft.pids.count + (draft.nameq.isEmpty ? 0 : 1) + (draft.hashq.isEmpty ? 0 : 1)
        case 8: n = (draft.dateFrom.isEmpty ? 0 : 1) + (draft.dateTo.isEmpty ? 0 : 1)
        default:
            let set = Set(groups.tabs.first { $0.0 == segs[i] }?.1 ?? [])
            n = draft.include.filter { set.contains($0) }.count + draft.exclude.filter { set.contains($0) }.count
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
        Section { ExcludePresetBox().listRowInsets(EdgeInsets()) }
        let inSections = Set(groups.tabs.filter { ["Inpaint", "Framing", "Male", "Body", "Scene"].contains($0.0) }
            .flatMap { $0.1 })
        let tags = tagNames.filter { !inSections.contains($0.0) }
        let pose = tags.filter { !catalog.isMeta($0.0) }
        let meta = tags.filter { catalog.isMeta($0.0) }
        if loading && tags.isEmpty {
            ProgressView()
        }
        if !pose.isEmpty {
            Section("Pose labels (tap: include, X: exclude)") {
                ForEach(pose, id: \.0) { t in tagRow(t.0, t.1) }
            }
        }
        if !meta.isEmpty {
            Section("Meta labels (tap: include, X: exclude)") {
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
        return HStack(spacing: 10) {
            Button {
                draft.exclude.removeAll { $0 == n }
                if st == 1 { draft.include.removeAll { $0 == n } } else { draft.include.append(n) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: st == 1 ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(st == 1 ? .green : .secondary)
                    Text(n).strikethrough(st == 2)
                    Spacer()
                    if count > 0 { Text(count.formatted()).font(.footnote).foregroundColor(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tag-" + n)
            .contextMenu {
                Button { Task { await hideStore.hide("label", n) } } label: { Label("Hide everywhere", systemImage: "eye.slash") }
            }
            Button {
                draft.include.removeAll { $0 == n }
                if st == 2 { draft.exclude.removeAll { $0 == n } } else { draft.exclude.append(n) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 34, height: 34)
                    .background(st == 2 ? Color(red: 0.63, green: 0.15, blue: 0.15) : Color.white.opacity(0.1), in: Circle())
                    .foregroundColor(st == 2 ? .white : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tagx-" + n)
        }
    }

    // MARK: label section tabs (Inpaint / Framing / Male / Body / Scene), same include / exclude rows

    @ViewBuilder
    private func sectionContent(_ title: String) -> some View {
        let names = (groups.tabs.first { $0.0 == title }?.1 ?? [])
            .filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        if title == "Inpaint" {
            let all = groups.inpaintNeeded
            let on = !all.isEmpty && all.allSatisfy { draft.exclude.contains($0) }
            Toggle("Exclude all inpaint needed", isOn: Binding(get: { on }, set: { v in
                draft.include.removeAll { all.contains($0) }
                draft.exclude.removeAll { all.contains($0) }
                if v { draft.exclude += all }
            }))
            .accessibilityIdentifier("filter-exclude-inpaint")
        }
        let shown = names.filter { (facets.labels[$0] ?? 0) > 0 || draft.include.contains($0) || draft.exclude.contains($0) }
        if shown.isEmpty { Text(loading ? "Loading..." : "None of these in this view").foregroundColor(.secondary) }
        ForEach(shown, id: \.self) { n in tagRow(n, facets.labels[n] ?? 0) }
    }

    // MARK: quick tags (include / exclude) and text filters

    @ViewBuilder
    private var quickTagContent: some View {
        Section("Quick tags (tap: must have, X: must not have)") {
            ForEach(QuickTags.all, id: \.key) { q in
                HStack(spacing: 10) {
                    Button {
                        draft.qtExclude.removeAll { $0 == q.key }
                        if let i = draft.qt.firstIndex(of: q.key) { draft.qt.remove(at: i) } else { draft.qt.append(q.key) }
                    } label: {
                        HStack {
                            Image(systemName: draft.qt.contains(q.key) ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(draft.qt.contains(q.key) ? .green : .secondary)
                            Text(q.title).strikethrough(draft.qtExclude.contains(q.key))
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        draft.qt.removeAll { $0 == q.key }
                        if let i = draft.qtExclude.firstIndex(of: q.key) { draft.qtExclude.remove(at: i) } else { draft.qtExclude.append(q.key) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 34, height: 34)
                            .background(draft.qtExclude.contains(q.key) ? Color(red: 0.63, green: 0.15, blue: 0.15) : Color.white.opacity(0.1), in: Circle())
                            .foregroundColor(draft.qtExclude.contains(q.key) ? .white : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var textContent: some View {
        Section("Filename contains (all-albums search)") {
            TextField("text in the filename", text: $draft.nameq)
                .textInputAutocapitalization(.never).autocorrectionDisabled(true)
        }
        Section("Hash contains (all-albums search)") {
            TextField("part of the signed hash", text: $draft.hashq)
                .textInputAutocapitalization(.never).autocorrectionDisabled(true)
        }
        Section("Prompt ids, comma separated") {
            TextField("PHXXC0, Q7SCN4", text: Binding(
                get: { draft.pids.joined(separator: ", ") },
                set: { draft.pids = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty } }))
                .textInputAutocapitalization(.characters).autocorrectionDisabled(true)
        }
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
                .contextMenu {
                    Button {
                        let kind = kp == \FilterState.chars ? "char" : (kp == \FilterState.series ? "series" : "label")
                        Task { await hideStore.hide(kind, r.key) }
                    } label: { Label("Hide everywhere", systemImage: "eye.slash") }
                }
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
            .contextMenu {
                Button { Task { await hideStore.hide("mix", r.id) } } label: { Label("Hide everywhere", systemImage: "eye.slash") }
            }
        }
    }

    // MARK: dates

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
}
