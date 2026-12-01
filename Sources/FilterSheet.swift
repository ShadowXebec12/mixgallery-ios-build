import SwiftUI

/// The web gallery's Filters panel, compact (#70 redesign): every category is a tab in a grid that
/// fits on screen (no sideways scroll), labels are chips (tap: include, again: exclude, again: off),
/// the hide-everywhere presets are one row that opens their editor, Clear / Apply stay at the bottom.
struct FilterSheet: View {
    let source: Source
    let onApply: (Source) -> Void

    @State private var draft: FilterState
    @State private var facets = FacetsResponse()
    @State private var tab = "Pose"
    @State private var query = ""
    @State private var loading = true
    @State private var err: String?
    @State private var showHide = false
    @State private var showHideTypes = false
    @AppStorage("hideAfterLabel") private var hideAfterLabel = false
    @StateObject private var catalog = LabelCatalog.shared
    @StateObject private var mixStore = MixStore.shared
    @Environment(\.dismiss) private var dismiss

    // sorting is not in here: it has its own button at the top right of the grid
    /// Label tabs = the tabs of label_groups.txt, in file order (the canonical grouping), then
    /// "Ungrouped" for labels in this view that no group lists. Then the non-label tabs.
    private static let ungrouped = "Ungrouped"
    private var groupTabNames: [String] { groups.tabs.map { $0.0 } }
    private var labelTabNames: [String] { groupTabNames + [Self.ungrouped] }
    private var tabs: [String] {
        labelTabNames + (groupTabNames.contains("Style") ? [] : ["Style"])
            + ["Chars", "Series", "Mixes", "Chunks", "Quick", "Text", "Dates"]
    }
    private var labelTabs: Set<String> { Set(labelTabNames) }
    private var chipTabs: Set<String> { labelTabs.union(["Style", "Quick"]) }

    @ObservedObject private var groups = LabelGroups.shared
    @ObservedObject private var hideStore = ExcludePresetStore.shared

    init(source: Source, onApply: @escaping (Source) -> Void) {
        self.source = source
        self.onApply = onApply
        _draft = State(initialValue: source.filter)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                topRow
                tabGrid
                hideRow
                activeRow
                if let e = err {
                    Text(e).font(.footnote).foregroundColor(.secondary).padding(.horizontal, 16)
                }
                if chipTabs.contains(tab) {
                    ScrollView { chipContent.padding(.horizontal, 14).padding(.bottom, 12) }
                } else {
                    List { listContent }.listStyle(.plain)
                }
            }
            .padding(.top, 4)
            .searchable(text: $query, prompt: labelTabs.contains(tab) ? "Search every label" : "Filter this list")
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
        }
        .sheet(isPresented: $showHide) {
            NavigationStack {
                ScrollView { ExcludePresetBox().padding(.top, 8) }
                    .navigationTitle("Hide everywhere")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showHide = false } } }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showHideTypes) {
            NavigationStack {
                HideTypesView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showHideTypes = false } } }
            }
        }
        .task {
            // #88: the counts go out first and load side by side with the lists (they used to wait for all four)
            let src = source
            let counts = Task { try await fetchFacets(src) }
            await groups.load()
            await catalog.load(v3: source.v3)
            await hideStore.load()
            await mixStore.load()
            do { facets = try await counts.value } catch { err = "Counts: " + error.localizedDescription }
            loading = false
        }
    }

    // MARK: top: favorites / untagged pills + match all / any on one line

    private var topRow: some View {
        HStack(spacing: 6) {
            pill("Favorites", on: draft.fav) { draft.fav.toggle() }
                .accessibilityIdentifier("filter-fav")
            pill("Untagged", on: draft.untagged) { draft.untagged.toggle() }
                .accessibilityIdentifier("filter-untagged")
            // images with a Pose / Framing / Secondary pose label are left out (server side)
            hideMenu
            Spacer()
            Picker("Match", selection: $draft.labelOr) {
                Text("All").tag(false)
                Text("Any").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 110)
            .disabled(draft.include.count < 2)
            .opacity(draft.include.count < 2 ? 0.45 : 1)
            .accessibilityIdentifier("filter-label-mode")
        }
        .padding(.horizontal, 14)
    }

    /// The Hide filters in one menu, so the row stays on one line. Number = how many are on.
    private var hideMenu: some View {
        let n = (draft.hidePosed == true ? 1 : 0) + (draft.hideMoved == true ? 1 : 0) + (hideAfterLabel ? 1 : 0)
        return Menu {
            // images with a Pose / Framing / Secondary pose label are left out (server side)
            Toggle("Posed", isOn: Binding(get: { draft.hidePosed == true }, set: { draft.hidePosed = $0 ? true : nil }))
                .accessibilityIdentifier("filter-hide-posed")
            // #106: images whose source file was moved into a Move folder (F-key AHK / app moves)
            Toggle("Moved", isOn: Binding(get: { draft.hideMoved == true }, set: { draft.hideMoved = $0 ? true : nil }))
                .accessibilityIdentifier("filter-hide-moved")
            // a setting, not a filter: on at once, in every view (images leave the grid once labeled)
            Toggle("After labeling", isOn: $hideAfterLabel)
                .accessibilityIdentifier("filter-hide-after-label")
            Divider()
            Button { showHideTypes = true } label: { Label("Which label types...", systemImage: "tag") }
                .accessibilityIdentifier("filter-hide-types")
        } label: {
            HStack(spacing: 4) {
                Text(n > 0 ? "Hide \(n)" : "Hide")
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.footnote.weight(.semibold)).lineLimit(1).fixedSize()
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(n > 0 ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
            .foregroundColor(n > 0 ? .white : .primary)
        }
        .accessibilityIdentifier("filter-hide-menu")
    }

    private func pill(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.footnote.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(on ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
                .foregroundColor(on ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: every category on screen: 3 rows of 5, badge = picks in that tab

    private var tabGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 5), spacing: 5) {
            ForEach(tabs, id: \.self) { t in
                Button { tab = t } label: {
                    Text(t).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(tab == t ? Color.white.opacity(0.9) : Color.white.opacity(0.09),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .foregroundColor(tab == t ? .black : .primary)
                        .overlay(alignment: .topTrailing) {
                            let n = badge(t)
                            if n > 0 {
                                Text("\(n)").font(.caption2.weight(.bold)).foregroundColor(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.accentColor, in: Capsule())
                                    .offset(x: 3, y: -5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("filter-tab-" + t)
            }
        }
        .padding(.horizontal, 14)
    }

    private var hideRow: some View {
        Button { showHide = true } label: {
            HStack {
                Image(systemName: "eye.slash")
                Text("Hide everywhere: \(hideStore.presets.filter { $0.on }.count) of \(hideStore.presets.count) presets on")
                Spacer()
                Text("edit").foregroundColor(.accentColor)
                Image(systemName: "chevron.right").font(.caption)
            }
            .font(.footnote).foregroundColor(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .accessibilityIdentifier("filter-hide")
    }

    /// What is picked right now, across every tab; tap one to drop it.
    @ViewBuilder
    private var activeRow: some View {
        let inc = draft.include, exc = draft.exclude
        if !inc.isEmpty || !exc.isEmpty {
            // its own short scroll box: 15 inpaint excludes used to push the label list off screen (#81)
            ScrollView {
                WrapLayout(spacing: 4) {
                    ForEach(inc, id: \.self) { n in
                        miniChip("+ " + n, Color(red: 0.12, green: 0.37, blue: 0.18)) { draft.include.removeAll { $0 == n } }
                    }
                    ForEach(exc, id: \.self) { n in
                        miniChip("- " + n, Color(red: 0.48, green: 0.14, blue: 0.14)) { draft.exclude.removeAll { $0 == n } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: inc.count + exc.count > 6 ? CGFloat(66) : nil)
            .fixedSize(horizontal: false, vertical: inc.count + exc.count <= 6)
            .padding(.horizontal, 14)
        }
    }

    private func miniChip(_ t: String, _ c: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t + "  ✕").font(.caption2.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(c, in: Capsule()).foregroundColor(.white)
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                let sort = draft.sort          // the sort belongs to the sort button, keep it
                draft = FilterState()
                draft.sort = sort
            } label: {
                Text("Clear").frame(width: 110).padding(.vertical, 12)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("filter-clear")
            Button {
                var s = source
                s.filter = draft
                onApply(s)
                dismiss()
            } label: {
                Text("Apply" + (draft.activeCount > 0 ? " (\(draft.activeCount))" : ""))
                    .font(.body.weight(.semibold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("filter-apply")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    // MARK: badges

    private func badge(_ t: String) -> Int {
        if labelTabs.contains(t) { return labelPicks(sectionNames(t)) }
        switch t {
        case "Style": return draft.styles.count
        case "Chars": return draft.chars.count
        case "Series": return draft.series.count
        case "Mixes": return draft.mixes.count
        case "Chunks": return draft.chunks.count
        case "Quick": return draft.qt.count + draft.qtExclude.count
        case "Text": return draft.pids.count + (draft.nameq.isEmpty ? 0 : 1) + (draft.hashq.isEmpty ? 0 : 1)
        case "Dates": return (draft.dateFrom.isEmpty ? 0 : 1) + (draft.dateTo.isEmpty ? 0 : 1)
        default: return labelPicks(sectionNames(t))
        }
    }

    private func labelPicks(_ names: [String]) -> Int {
        let s = Set(names)
        return draft.include.filter { s.contains($0) }.count + draft.exclude.filter { s.contains($0) }.count
    }

    // MARK: label sources

    /// label -> count in this view (falls back to the catalog with 0), styles left out
    private var labelCounts: [String: Int] {
        var counts = facets.labels
        if counts.isEmpty { for n in catalog.names { counts[n] = 0 } }
        for n in draft.include + draft.exclude where counts[n] == nil { counts[n] = 0 }
        // only when Style is the old separate tab: label_groups.txt has its own Style tab now, and dropping
        // them here put every style label (also char ref, Vibe transfer) under "Not in this view"
        if !groupTabNames.contains("Style") { for s in facets.styles.keys { counts[s] = nil } }
        return counts
    }

    /// every label some label_groups.txt tab lists
    private var groupedSet: Set<String> { Set(groups.tabs.flatMap { $0.1 }) }

    private func sorted(_ names: [String]) -> [String] {
        let c = labelCounts
        return names.sorted { (c[$0] ?? 0) != (c[$1] ?? 0) ? (c[$0] ?? 0) > (c[$1] ?? 0) : $0 < $1 }
    }

    /// One label tab: every label of it in label_groups.txt order (subgroups included), also those
    /// with 0 images in this view (#81: show all filters, not just what is in view). "Ungrouped" =
    /// every DOpus label no group lists, most used here first.
    private func sectionNames(_ t: String) -> [String] {
        if t == Self.ungrouped {
            let g = groupedSet
            var all = Set(labelCounts.keys)
            for n in catalog.names where groupTabNames.contains("Style") || facets.styles[n] == nil { all.insert(n) }
            return sorted(all.filter { !g.contains($0) })
        }
        var seen = Set<String>()
        return (groups.tabs.first { $0.0 == t }?.1 ?? []).filter { seen.insert($0).inserted }
    }

    // MARK: chip tabs

    @ViewBuilder
    private var labelTabContent: some View {
                VStack(alignment: .leading, spacing: 10) {
                    if tab == "Inpaint" {
                        let all = groups.inpaintNeeded
                        let on = !all.isEmpty && all.allSatisfy { draft.exclude.contains($0) }
                        Toggle("Exclude all inpaint needed", isOn: Binding(get: { on }, set: { v in
                            draft.include.removeAll { all.contains($0) }
                            draft.exclude.removeAll { all.contains($0) }
                            if v { draft.exclude += all }
                        }))
                        .font(.footnote)
                        .accessibilityIdentifier("filter-exclude-inpaint")
                    }
                    // #84: labels present in this view first (most used first), then the rest
                    let names = sectionNames(tab)
                    let c = labelCounts
                    // #90: in a pose drawer view the pose(s) being shown come first
                    let inView = source.kind == .posetag ? Set(((source.tags ?? []) + [source.sub ?? ""]).map { $0.lowercased() }) : []
                    let hereAll = sorted(names.filter { (c[$0] ?? 0) > 0 || draft.include.contains($0) || draft.exclude.contains($0) })
                    let here = hereAll.filter { inView.contains($0.lowercased()) } + hereAll.filter { !inView.contains($0.lowercased()) }
                    let hereSet = Set(here)
                    let rest = names.filter { !hereSet.contains($0) }
                    if !here.isEmpty && !rest.isEmpty {
                        Text("In this view").font(.caption).foregroundColor(.secondary)
                    }
                    chipCloud(here.map { labelChip($0) },
                              empty: loading ? "Loading..." : (rest.isEmpty ? "None of these in this view" : ""))
                    if !rest.isEmpty {
                        Text("Not in this view").font(.caption).foregroundColor(.secondary)
                        chipCloud(rest.map { labelChip($0) }, empty: "")
                    }
                }
    }

    @ViewBuilder
    private var chipContent: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        if labelTabs.contains(tab) && !q.isEmpty {
            // search covers every label tab at once
            let hits = sorted(Array(Set(labelTabNames.flatMap { sectionNames($0) }))
                .filter { LabelMatch.matches($0, q) })
            chipCloud(hits.map { labelChip($0) }, empty: "No label matches")
        } else if labelTabs.contains(tab) {
            labelTabContent
        } else {
            switch tab {
            case "Style":
                let rows = facetRows(facets.styles, \.styles)
                chipCloud(rows.map { r in
                    ChipSpec(id: "style-" + r.key, title: r.key, count: r.value,
                             state: draft.styles.contains(r.key) ? 1 : 0, hideKind: "label") {
                        if let i = draft.styles.firstIndex(of: r.key) { draft.styles.remove(at: i) } else { draft.styles.append(r.key) }
                    }
                }, empty: loading ? "Loading..." : "No styles here")
            case "Quick":
                chipCloud(QuickTags.all.map { q in
                    ChipSpec(id: "qt-" + q.key, title: q.title, count: 0,
                             state: draft.qt.contains(q.key) ? 1 : (draft.qtExclude.contains(q.key) ? 2 : 0), hideKind: nil) {
                        if draft.qt.contains(q.key) {
                            draft.qt.removeAll { $0 == q.key }; draft.qtExclude.append(q.key)
                        } else if draft.qtExclude.contains(q.key) {
                            draft.qtExclude.removeAll { $0 == q.key }
                        } else { draft.qt.append(q.key) }
                    }
                }, empty: "")
            default:
                EmptyView()
            }
        }
    }

    private struct ChipSpec: Identifiable {
        let id: String
        let title: String
        let count: Int
        let state: Int          // 0 off, 1 include, 2 exclude
        let hideKind: String?
        let tap: () -> Void
    }

    /// Tap cycles: off -> include -> exclude -> off (the web's tick, then its X).
    private func labelChip(_ n: String) -> ChipSpec {
        let st = draft.include.contains(n) ? 1 : (draft.exclude.contains(n) ? 2 : 0)
        return ChipSpec(id: "tag-" + n, title: n, count: labelCounts[n] ?? facets.labels[n] ?? 0, state: st, hideKind: "label") {
            switch st {
            case 0: draft.exclude.removeAll { $0 == n }; draft.include.append(n)
            case 1: draft.include.removeAll { $0 == n }; draft.exclude.append(n)
            default: draft.exclude.removeAll { $0 == n }
            }
        }
    }

    @ViewBuilder
    private func chipCloud(_ chips: [ChipSpec], empty: String) -> some View {
        if chips.isEmpty {
            if !empty.isEmpty { Text(empty).font(.footnote).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        } else {
            WrapLayout(spacing: 6) {
                ForEach(chips) { c in chipView(c) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func chipView(_ c: ChipSpec) -> some View {
        let bg: Color = c.state == 1 ? Color(red: 0.12, green: 0.37, blue: 0.18)
            : (c.state == 2 ? Color(red: 0.48, green: 0.14, blue: 0.14) : Color.white.opacity(0.1))
        return Button(action: c.tap) {
            HStack(spacing: 5) {
                Text(c.title).strikethrough(c.state == 2).lineLimit(1)
                if c.count > 0 { Text(c.count.formatted()).foregroundColor(c.state == 0 ? .secondary : .white.opacity(0.75)) }
            }
            .font(.footnote)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(bg, in: RoundedRectangle(cornerRadius: 8))
            .foregroundColor(c.state == 0 ? .primary : .white)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(c.id)
        .accessibilityValue(c.state == 1 ? "include" : (c.state == 2 ? "exclude" : "off"))
        .contextMenu {
            if let k = c.hideKind {
                Button { Task { await hideStore.hide(k, c.title) } } label: { Label("Hide everywhere", systemImage: "eye.slash") }
                if k == "label" && c.state != 2 {
                    // #84: hide only in this view (an exclude in this view's filter)
                    Button {
                        draft.include.removeAll { $0 == c.title }
                        draft.styles.removeAll { $0 == c.title }
                        draft.exclude.append(c.title)
                    } label: { Label("Hide in this view only", systemImage: "eye.slash.circle") }
                }
            }
        }
    }

    // MARK: list tabs (characters, series, mixes, chunks, text, dates)

    @ViewBuilder
    private var listContent: some View {
        switch tab {
        case "Chars": multiList(facets.chars, \.chars)
        case "Series": multiList(facets.series, \.series)
        case "Mixes": mixList
        case "Chunks": multiList(facets.chunks, \.chunks)
        case "Text": textContent
        default: datesContent
        }
    }

    private func facetRows(_ counts: [String: Int], _ kp: WritableKeyPath<FilterState, [String]>) -> [(key: String, value: Int)] {
        var map = counts
        for n in draft[keyPath: kp] where map[n] == nil { map[n] = 0 }
        let q = query.trimmingCharacters(in: .whitespaces)
        return map.filter { q.isEmpty || $0.key.localizedCaseInsensitiveContains(q) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { (key: $0.key, value: $0.value) }
    }

    private func multiList(_ counts: [String: Int], _ kp: WritableKeyPath<FilterState, [String]>) -> some View {
        let rows = facetRows(counts, kp)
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

    // #106: pick dates on a calendar (presets on top), no typing
    @ViewBuilder
    private var datesContent: some View {
        DateRangeSection(from: $draft.dateFrom, to: $draft.dateTo)
    }
}
