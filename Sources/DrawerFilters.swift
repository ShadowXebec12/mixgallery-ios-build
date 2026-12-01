import SwiftUI

/// Sidebar Tags tab, "All filters" mode: every Filters sheet group as a collapsible list, counted
/// for the view that is open now. Tick = include, X = exclude; every pick changes only this view.
/// Group order comes from Settings > Order > Drawer filter groups.
struct DrawerAllFilters: View {
    let current: Source?
    let query: String
    let onFilter: (Source) -> Void

    @State private var facets = FacetsResponse()
    @State private var loading = false
    @State private var err = ""
    @AppStorage("drawerExpanded") private var expandedRaw = "Chars,Series,Mixes"
    @ObservedObject private var groups = LabelGroups.shared
    @ObservedObject private var catalog = LabelCatalog.shared
    @ObservedObject private var mixStore = MixStore.shared

    /// The old fixed label groups in Settings > Order. Where the first of them sits, the drawer shows the
    /// label_groups.txt tabs instead (file order, same as the Filters sheet and label sheet), then Ungrouped.
    private static let oldLabelIds: Set<String> = ["Pose", "Meta", "Inpaint", "Frame", "Male", "Body", "Scene"]
    private static let ungrouped = "Ungrouped"
    private var groupTabNames: [String] { groups.tabs.map { $0.0 } }

    private var drawerGroupIds: [String] {
        var out: [String] = [], placed = false
        for id in OrderList.drawerGroups.visible {
            if Self.oldLabelIds.contains(id) {
                if !placed { out += groupTabNames + [Self.ungrouped]; placed = true }
            } else if id == "Style" && groupTabNames.contains("Style") {
                continue                      // label_groups has its own Style tab
            } else {
                out.append(id)
            }
        }
        return out
    }

    private var q: String { query.trimmingCharacters(in: .whitespaces) }
    /// The view the picks change: the open one when it takes filters, else All albums of the same
    /// version (#79: the drawer was greyed out everywhere else; a pick now opens All albums with it).
    private var target: Source {
        if let s = current, s.supportsFilters { return s }
        return Source(kind: .global, name: "", v3: current?.v3 ?? false, v5: current?.v5, col: current?.col)
    }
    private var f: FilterState { target.filter }
    private var expanded: Set<String> { Set(expandedRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        let s = target
        List {
            header(s)
            ForEach(drawerGroupIds, id: \.self) { g in group(g) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .task(id: s.identityIgnoringSort) { await load(s) }
    }

    // MARK: header: scope line + match any / all

    @ViewBuilder
    private func header(_ s: Source) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
            Text(facets.total > 0 ? "In this view: \(facets.total.formatted()) imgs" : "In this view: " + s.title)
                .lineLimit(1)
            Spacer()
            if loading { ProgressView().scaleEffect(0.7) }
        }
        .font(.footnote).foregroundColor(.accentColor)
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        if !err.isEmpty {
            Text(err).font(.caption).foregroundColor(.secondary)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        Picker("Match", selection: Binding(get: { f.labelOr }, set: { v in edit { $0.labelOr = v } })) {
            Text("Match any").tag(true)
            Text("Match all").tag(false)
        }
        .pickerStyle(.segmented)
        .disabled(f.include.count < 2)
        .opacity(f.include.count < 2 ? 0.5 : 1)
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        .accessibilityIdentifier("drawer-all-mode")
    }

    // MARK: one group

    private struct RowSpec: Identifiable {
        let id: String
        let title: String
        var sub: String? = nil
        let count: Int
        let state: Int              // 0 off, 1 include, 2 exclude
        let tick: () -> Void
        var x: (() -> Void)? = nil
    }

    @ViewBuilder
    private func group(_ g: String) -> some View {
        let rows = rowsFor(g)
        let isText = g == "Text" || g == "Dates"
        if isText || !rows.isEmpty || q.isEmpty {
            let open = !q.isEmpty || expanded.contains(g)
            Button { toggleExpanded(g) } label: {
                HStack {
                    Text(g).font(.subheadline.weight(.semibold))
                    if !isText { Text("\(rows.count)").font(.footnote).foregroundColor(.secondary) }
                    let picked = rows.filter { $0.state != 0 }.count
                    if picked > 0 {
                        Text("\(picked)").font(.caption2.weight(.bold)).foregroundColor(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.accentColor, in: Capsule())
                    }
                    Spacer()
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption).foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("drawer-group-" + g)
            if open {
                if g == "Text" { textRows } else if g == "Dates" { dateRows } else {
                    if rows.isEmpty {
                        Text(loading ? "Loading..." : "None in this view").font(.footnote).foregroundColor(.secondary)
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                    }
                    ForEach(Array(rows.prefix(300))) { r in row(r) }
                }
            }
        }
    }

    private func row(_ r: RowSpec) -> some View {
        HStack(spacing: 10) {
            Button(action: r.tick) {
                Image(systemName: r.state == 1 ? "checkmark.square.fill" : "square")
                    .font(.system(size: 19))
                    .foregroundColor(r.state == 1 ? .blue : .secondary)
                    .frame(width: 26, height: 34)
            }
            .buttonStyle(.plain)
            Button(action: r.tick) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.title).lineLimit(2).strikethrough(r.state == 2)
                        if let s = r.sub { Text(s).font(.caption2).foregroundColor(.secondary) }
                    }
                    Spacer()
                    if r.count > 0 { Text(r.count.formatted()).font(.footnote).foregroundColor(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let x = r.x {
                Button(action: x) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(r.state == 2 ? Color(red: 0.63, green: 0.15, blue: 0.15) : Color.white.opacity(0.1), in: Circle())
                        .foregroundColor(r.state == 2 ? .white : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("drawer-x-" + r.id)
            }
        }
        .listRowBackground(r.state == 1 ? Color.white.opacity(0.14) : Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityIdentifier("drawer-row-" + r.id)
    }

    // MARK: rows per group (same grouping as the Filters sheet)

    private func match(_ s: String) -> Bool { LabelMatch.matches(s, q) }

    private var labelCounts: [String: Int] {
        var counts = facets.labels
        if counts.isEmpty { for n in catalog.names { counts[n] = 0 } }
        for n in f.include + f.exclude where counts[n] == nil { counts[n] = 0 }
        if !groupTabNames.contains("Style") { for s in facets.styles.keys { counts[s] = nil } }
        return counts
    }

    private var groupedSet: Set<String> { Set(groups.tabs.flatMap { $0.1 }) }

    private func byCount(_ map: [String: Int]) -> [(key: String, value: Int)] {
        map.filter { match($0.key) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { (key: $0.key, value: $0.value) }
    }

    private func labelRow(_ n: String, _ c: Int) -> RowSpec {
        let st = f.include.contains(n) ? 1 : (f.exclude.contains(n) ? 2 : 0)
        return RowSpec(id: "label-" + n, title: n, count: c, state: st,
                       tick: { edit { fs in
                           fs.exclude.removeAll { $0 == n }
                           if fs.include.contains(n) { fs.include.removeAll { $0 == n } } else { fs.include.append(n) }
                       } },
                       x: { edit { fs in
                           fs.include.removeAll { $0 == n }
                           if fs.exclude.contains(n) { fs.exclude.removeAll { $0 == n } } else { fs.exclude.append(n) }
                       } })
    }

    private func listRows(_ counts: [String: Int], _ kp: WritableKeyPath<FilterState, [String]>, _ kind: String,
                          title: (String) -> String = { $0 }, sub: (String) -> String? = { _ in nil }) -> [RowSpec] {
        var map = counts
        for n in f[keyPath: kp] where map[n] == nil { map[n] = 0 }
        return map.filter { match($0.key) || match(title($0.key)) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { e -> RowSpec in
                let k = e.key, v = e.value
                return RowSpec(id: kind + "-" + k, title: title(k), sub: sub(k), count: v,
                        state: f[keyPath: kp].contains(k) ? 1 : 0,
                        tick: { edit { fs in
                            if let i = fs[keyPath: kp].firstIndex(of: k) { fs[keyPath: kp].remove(at: i) }
                            else { fs[keyPath: kp].append(k) }
                        } })
            }
    }

    private func rowsFor(_ g: String) -> [RowSpec] {
        if let names = groups.tabs.first(where: { $0.0 == g })?.1 {
            // a label_groups.txt tab: file order, only labels in this view (or picked)
            let c = facets.labels, none = c.isEmpty
            var seen = Set<String>()
            return names.filter { (none || (c[$0] ?? 0) > 0 || f.include.contains($0) || f.exclude.contains($0))
                                  && match($0) && seen.insert($0).inserted }
                .map { labelRow($0, c[$0] ?? 0) }
        }
        if g == Self.ungrouped {
            let g2 = groupedSet
            return byCount(labelCounts.filter { !g2.contains($0.key) }).map { labelRow($0.key, $0.value) }
        }
        switch g {
        case "Chars": return listRows(facets.chars, \.chars, "char")
        case "Series": return listRows(facets.series, \.series, "series")
        case "Mixes":
            return listRows(facets.mixes, \.mixes, "mix", title: { mixStore.title(for: $0) },
                            sub: { id in mixStore.title(for: id) == id ? nil : id })
        case "Chunks": return listRows(facets.chunks, \.chunks, "chunk")
        case "Style": return listRows(facets.styles, \.styles, "style")
        case "Quick":
            return QuickTags.all.filter { match($0.title) }.map { qt in
                let st = f.qt.contains(qt.key) ? 1 : (f.qtExclude.contains(qt.key) ? 2 : 0)
                return RowSpec(id: "qt-" + qt.key, title: qt.title, count: 0, state: st,
                               tick: { edit { fs in
                                   fs.qtExclude.removeAll { $0 == qt.key }
                                   if fs.qt.contains(qt.key) { fs.qt.removeAll { $0 == qt.key } } else { fs.qt.append(qt.key) }
                               } },
                               x: { edit { fs in
                                   fs.qt.removeAll { $0 == qt.key }
                                   if fs.qtExclude.contains(qt.key) { fs.qtExclude.removeAll { $0 == qt.key } } else { fs.qtExclude.append(qt.key) }
                               } })
            }
        case "Text", "Dates": return []
        default:
            return []
        }
    }

    // MARK: text and dates (typed, applied on Return)

    @State private var nameq = ""
    @State private var hashq = ""
    @State private var pids = ""
    @State private var dateFrom = ""
    @State private var dateTo = ""

    @ViewBuilder
    private var textRows: some View {
        field("Filename contains", $nameq) { v in edit { $0.nameq = v } }
        field("Hash contains", $hashq) { v in edit { $0.hashq = v } }
        field("Prompt ids, comma separated", $pids) { v in
            edit { $0.pids = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty } }
        }
    }

    @ViewBuilder
    private var dateRows: some View {
        // #106: calendar pickers, applied as soon as a day is picked
        CompactDateField(title: "From", value: $dateFrom) { v in edit { $0.dateFrom = v } }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
        CompactDateField(title: "To", value: $dateTo) { v in edit { $0.dateTo = v } }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }

    private func field(_ ph: String, _ b: Binding<String>, _ commit: @escaping (String) -> Void) -> some View {
        TextField(ph, text: b)
            .textInputAutocapitalization(.never).autocorrectionDisabled(true)
            .font(.footnote)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .onSubmit { commit(b.wrappedValue.trimmingCharacters(in: .whitespaces)) }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }

    // MARK: apply + load

    private func edit(_ change: (inout FilterState) -> Void) {
        var s = target
        change(&s.filter)
        onFilter(s)
    }

    private func toggleExpanded(_ g: String) {
        var e = expanded
        if e.contains(g) { e.remove(g) } else { e.insert(g) }
        expandedRaw = e.sorted().joined(separator: ",")
    }

    private func load(_ s: Source) async {
        loading = true
        defer { loading = false }
        nameq = s.filter.nameq; hashq = s.filter.hashq; pids = s.filter.pids.joined(separator: ", ")
        dateFrom = s.filter.dateFrom; dateTo = s.filter.dateTo
        let counts = Task { try await fetchFacets(s) }     // #88: side by side with the lists below
        await groups.load()
        await catalog.load(v3: s.v3)
        await mixStore.load()
        do {
            let r = try await counts.value
            if s.identityIgnoringSort == target.identityIgnoringSort { facets = r; err = "" }
        } catch is CancellationError {
        } catch {
            err = "Counts: " + error.localizedDescription
        }
        if s.kind == .global && !s.filter.isActive {
            err = "All albums: counts show once something is picked."
        }
    }
}
