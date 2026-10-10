import SwiftUI

// MARK: - Paged grid model

@MainActor
final class GridModel: ObservableObject {
    @Published var rows: [Row] = []
    @Published var total = 0
    @Published var loading = false
    @Published var error: String?
    private var page = 0
    private var done = false
    private let fetch: (Int) async throws -> ([Row], Int)

    init(fetch: @escaping (Int) async throws -> ([Row], Int)) { self.fetch = fetch }

    func loadFirst() async {
        guard rows.isEmpty, !loading else { return }
        await run()
    }

    func loadMore() {
        guard !loading, !done else { return }
        Task { await run() }
    }

    private func run() async {
        loading = true
        defer { loading = false }
        do {
            let (r, t) = try await fetch(page)
            total = t
            if r.isEmpty {
                done = true
            } else {
                rows.append(contentsOf: r)
                page += 1
                if rows.count >= t { done = true }
            }
        } catch {
            self.error = error.localizedDescription
            done = true
        }
    }
}

struct Opened: Identifiable {
    let index: Int
    var autoplay = false
    var id: String { "\(index)-\(autoplay)" }
}

// MARK: - Grid screen: grid + selection + batch actions

struct GridScreen: View {
    let source: Source
    let shape: ThumbShape
    @Binding var selecting: Bool
    @Binding var autoplay: Bool

    @StateObject private var model: GridModel
    @State private var opened: Opened?
    @State private var selected: Set<Int> = []
    @State private var toast: String?
    @State private var showLabelPicker = false
    @State private var showAlbumPicker = false

    init(source: Source, shape: ThumbShape, selecting: Binding<Bool>, autoplay: Binding<Bool>) {
        self.source = source
        self.shape = shape
        _selecting = selecting
        _autoplay = autoplay
        _model = StateObject(wrappedValue: GridModel(fetch: { page in try await fetchPage(source, page) }))
    }

    var body: some View {
        ZStack {
            GridRepresentable(rows: model.rows,
                              shape: shape,
                              selecting: selecting,
                              selected: $selected,
                              onOpen: { i in opened = Opened(index: i) },
                              onNearEnd: { model.loadMore() },
                              onBeginSelect: { i in selected = [i]; selecting = true })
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
                if model.total > 0 && !selecting {
                    Text("\(model.rows.count.formatted()) / \(model.total.formatted())")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("grid-count")
                }
                if selecting { batchBar }
            }
            .padding(.bottom, 8)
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
        .task { await model.loadFirst() }
        .onChange(of: selecting) { on in if !on { selected = [] } }
        .onChange(of: autoplay) { on in
            guard on else { return }
            if !model.rows.isEmpty { opened = Opened(index: selected.min() ?? 0, autoplay: true) }
            autoplay = false
        }
        .fullScreenCover(item: $opened) { o in
            ViewerRepresentable(rows: model.rows, start: o.index, isV3: source.v3, autoplay: o.autoplay,
                                onClose: { opened = nil })
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showLabelPicker) {
            LabelPickerSheet(v3: source.v3) { label in batchLabel(label) }
        }
        .sheet(isPresented: $showAlbumPicker) {
            AlbumPickerSheet { names in batchImmich(names) }
        }
    }

    // MARK: batch bar

    private var batchBar: some View {
        VStack(spacing: 6) {
            Text("\(selected.count) selected").font(.footnote.weight(.semibold))
                .accessibilityIdentifier("batch-count")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Select all", "checkmark.circle") { selected = Set(0..<model.rows.count) }
                    chip("Clear", "xmark.circle") { selected = [] }
                    Menu {
                        Button("Copy filenames") { copyJoined { $0.n } }
                        Button("Copy paths") { copyJoined { $0.p } }
                        Button("Copy hashes") { copyJoined { $0.h ?? "" } }
                    } label: { chipLabel("Copy", "doc.on.doc") }
                        .accessibilityIdentifier("batch-Copy")
                    chip("Fav", "heart") { batchFav(true) }
                    Menu {
                        ForEach([5, 4, 3, 2, 1], id: \.self) { n in
                            Button(String(repeating: "★", count: n)) { batchRate(n) }
                        }
                        Button("Clear rating") { batchRate(0) }
                    } label: { chipLabel("Rate", "star") }
                        .accessibilityIdentifier("batch-Rate")
                    Menu {
                        Button("Bad") { batchQuickTag("bad") }
                        Button("Average") { batchQuickTag("average") }
                        Button("No name") { batchQuickTag("no_name") }
                        Button("Cref") { batchQuickTag("cref") }
                        Button("i2i only") { batchQuickTag("i2i_only") }
                        Button("Watermark") { batchQuickTag("watermark") }
                    } label: { chipLabel("Quick tag", "tag") }
                        .accessibilityIdentifier("batch-QuickTag")
                    chip("Label...", "tag.circle") { showLabelPicker = true }
                    chip("Immich...", "photo.on.rectangle.angled") { showAlbumPicker = true }
                    chip("PC clip", "desktopcomputer") { batchPcClip() }
                    chip("Done", "checkmark") { selecting = false }
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 8)
        .accessibilityIdentifier("batch-bar")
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

    // MARK: batch actions

    private var selectedRows: [Row] {
        selected.sorted().compactMap { $0 < model.rows.count ? model.rows[$0] : nil }
    }

    private func show(_ t: String) {
        toast = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { if toast == t { toast = nil } }
    }

    private func copyJoined(_ f: (Row) -> String) {
        let rs = selectedRows
        guard !rs.isEmpty else { show("Nothing selected"); return }
        Clip.copy(rs.map(f).filter { !$0.isEmpty }.joined(separator: "\n"))
        show("Copied \(rs.count)")
    }

    private func batch(_ title: String, _ op: @escaping (Row) async throws -> Void) {
        let rs = selectedRows
        guard !rs.isEmpty else { show("Nothing selected"); return }
        Task { @MainActor in
            var failed = 0
            var lastErr = ""
            for (i, r) in rs.enumerated() {
                show("\(title) \(i + 1)/\(rs.count)")
                do { try await op(r) } catch { failed += 1; lastErr = error.localizedDescription }
            }
            show(failed == 0 ? "\(title): \(rs.count) done" : "\(title): \(rs.count - failed) done, \(failed) failed (\(lastErr))")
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
        batch(n == 0 ? "Clear rating" : "Rate \(n)") { r in
            try await API.postJSON("/rate", ["path": r.p, "value": n])
            await MainActor.run { RatingsStore.shared.setStar(r.p, n) }
        }
    }

    private func batchQuickTag(_ key: String) {
        let v3 = source.v3
        batch("Tag " + key) { r in
            try await API.postJSON("/quicktag_append", ["path": r.p, "list": key, "v3": v3])
        }
    }

    private func batchLabel(_ label: String) {
        batch("Label " + label) { r in
            try await API.postJSON("/label", ["path": r.p, "label": label, "op": "add"])
        }
    }

    private func batchImmich(_ albums: [String]) {
        let paths = selectedRows.map { $0.p }
        guard !paths.isEmpty, !albums.isEmpty else { show("Nothing selected"); return }
        show("Immich: sending \(paths.count)...")
        Task { @MainActor in
            do {
                try await API.postJSON("/immich_add_paths", ["paths": paths, "albums": albums], timeout: 180)
                show("Immich: \(paths.count) added to \(albums.joined(separator: ", "))")
            } catch {
                show("Immich failed: " + error.localizedDescription)
            }
        }
    }

    private func batchPcClip() {
        let paths = selectedRows.map { $0.p }
        guard !paths.isEmpty else { show("Nothing selected"); return }
        Task { @MainActor in
            do {
                try await API.postJSON("/clip_paths_pc", ["paths": paths, "paste": false])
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
    let onPick: (String) -> Void
    @StateObject private var catalog = LabelCatalog.shared
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(catalog.names.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { n in
                    Button { onPick(n); dismiss() } label: {
                        HStack {
                            Image(systemName: catalog.isMeta(n) ? "tag.fill" : "tag")
                            Text(n)
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Filter labels")
            .navigationTitle("Add label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await catalog.load(v3: v3) }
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

// MARK: - Sidebar (albums, tags, mixes)

struct SideItem: Identifiable, Hashable {
    let name: String
    let count: Int
    var title: String? = nil
    var group: String? = nil
    var id: String { name }
}

struct SidebarView: View {
    let current: Source?
    let onPick: (Source) -> Void
    let onSettings: () -> Void

    @State private var seg = 0
    @State private var v3 = false
    @State private var albums: [SideItem] = []
    @State private var labels: [SideItem] = []
    @State private var mixes: [SideItem] = []
    @State private var filter = ""
    @State private var err: String?
    @State private var mixGroup = "chunk"

    private var items: [SideItem] {
        var base = seg == 0 ? albums : (seg == 1 ? labels : mixes)
        if seg == 2 { base = base.filter { $0.group == mixGroup } }
        if filter.isEmpty { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(filter) || ($0.title ?? "").localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                segButton(0, "rectangle.stack", "side-albums")
                segButton(1, "tag", "side-tags")
                segButton(2, "paintpalette", "side-mixes")
            }
            .padding(8)
            .background(Color.white.opacity(0.08), in: Capsule())
            .padding(.horizontal, 14).padding(.top, 14)

            if seg != 2 {
                Picker("Version", selection: $v3) {
                    Text("4.5 / V5").tag(false)
                    Text("V3").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14).padding(.top, 10)
                .accessibilityIdentifier("side-version")
            }

            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Filter", text: $filter)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .accessibilityIdentifier("side-filter")
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 14).padding(.top, 10)

            if seg == 2 {
                MixGroupChips(selected: $mixGroup,
                              counts: Dictionary(grouping: mixes, by: { $0.group ?? "v45" }).mapValues { $0.count })
                    .padding(.horizontal, 14).padding(.top, 8)
            }

            if let e = err, items.isEmpty {
                Text(e).font(.footnote).foregroundColor(.secondary).padding()
                Spacer()
            } else {
                List(items) { it in
                    Button { onPick(source(for: it)) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: seg == 0 ? "rectangle.stack" : (seg == 1 ? "tag" : "paintpalette"))
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.title ?? it.name).lineLimit(2)
                                if it.title != nil {
                                    Text(it.name).font(.caption2).foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            if it.count > 0 {
                                Text(it.count.formatted()).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(isCurrent(it) ? Color.white.opacity(0.14) : Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("side-row-" + it.name)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("side-list")
            }

            HStack {
                Button(action: onSettings) {
                    Image(systemName: "gearshape").font(.system(size: 20))
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .accessibilityIdentifier("side-settings")
                Spacer()
                Menu {
                    Button("Refresh lists") { Task { await load() } }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 20))
                        .frame(width: 64, height: 44)
                        .background(Color.white.opacity(0.1), in: Capsule())
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .task { await load() }
        .onChange(of: v3) { _ in Task { await load() } }
    }

    private func segButton(_ i: Int, _ symbol: String, _ id: String) -> some View {
        Button { seg = i } label: {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(seg == i ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func source(for it: SideItem) -> Source {
        switch seg {
        case 0:
            return Source(kind: .album, name: it.name, v3: v3)
        case 1:
            // a tag picked while an album of the same version is open is scoped to that album
            let pose = (current?.v3 == v3) ? current?.albumName : nil
            return Source(kind: .label, name: it.name, pose: pose, v3: v3)
        default:
            return Source(kind: .mix, name: it.name)
        }
    }

    private func isCurrent(_ it: SideItem) -> Bool {
        guard let c = current else { return false }
        switch (seg, c.kind) {
        case (0, .album): return c.name == it.name && c.v3 == v3
        case (1, .label): return c.name == it.name
        case (2, .mix): return c.name == it.name
        default: return false
        }
    }

    private func load() async {
        err = nil
        do {
            let poses = try await API.get([Pose].self, v3 ? "/v3poses" : "/poses")
            albums = poses.map { SideItem(name: $0.pose, count: $0.count) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch { err = error.localizedDescription }
        do {
            let r = try await API.get(LabelsResponse.self, v3 ? "/v3labels" : "/labels", ["counts": "1"])
            let counts = r.counts ?? [:]
            var names = Set(r.all)
            for k in counts.keys { names.insert(k) }
            labels = names.map { SideItem(name: $0, count: counts[$0] ?? 0) }
                .filter { counts.isEmpty || $0.count > 0 }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch { if err == nil { err = error.localizedDescription } }
        await MixStore.shared.load(force: true)
        mixes = MixStore.shared.items.map { SideItem(name: $0.id, count: $0.count, title: $0.name, group: $0.group) }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @AppStorage("server") private var server = API.defaultServer
    @AppStorage("sendToPC") private var sendToPC = true
    @AppStorage("thumbShape") private var shapeRaw = ThumbShape.tall.rawValue
    @State private var status = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Gallery server") {
                    TextField(API.defaultServer, text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .accessibilityIdentifier("settings-server")
                    Button("Test connection") { Task { await test() } }
                        .accessibilityIdentifier("settings-test")
                    if !status.isEmpty {
                        Text(status).font(.footnote).foregroundColor(.secondary)
                            .accessibilityIdentifier("settings-status")
                    }
                }
                Section("Thumbnails") {
                    Picker("Shape", selection: $shapeRaw) {
                        ForEach(ThumbShape.allCases) { s in Text(s.title).tag(s.rawValue) }
                    }
                }
                Section("Copy") {
                    Toggle("Also send copied text to the PC clipboard", isOn: $sendToPC)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func test() async {
        status = "Testing..."
        do {
            let p = try await API.get([Pose].self, "/poses")
            status = "Connected. \(p.count) albums."
        } catch {
            status = "Failed: " + error.localizedDescription
        }
    }
}

// MARK: - Root

@main
struct MixGalleryApp: App {
    init() {
        // An earlier build stored an empty address; an empty value must fall back to the real one.
        let d = UserDefaults.standard
        if (d.string(forKey: "server") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            d.set(API.defaultServer, forKey: "server")
        }
    }

    var body: some Scene {
        WindowGroup {
            BrowserView().preferredColorScheme(.dark)
        }
    }
}

struct BrowserView: View {
    @State private var source: Source?
    @State private var open = false
    @State private var dragX: CGFloat = 0
    @State private var showSettings = false
    @State private var showFilters = false
    @State private var selecting = false
    @State private var autoplay = false
    @State private var search = ""
    @AppStorage("server") private var server = API.defaultServer
    @AppStorage("thumbShape") private var shapeRaw = ThumbShape.tall.rawValue

    private var shape: ThumbShape { ThumbShape(rawValue: shapeRaw) ?? .tall }

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width * 0.84, 360)
            let closedX = -(w + 16)
            let base: CGFloat = open ? 0 : closedX
            let x = min(0, max(closedX, base + dragX))

            ZStack(alignment: .leading) {
                NavigationStack {
                    Group {
                        if let s = source {
                            GridScreen(source: s, shape: shape, selecting: $selecting, autoplay: $autoplay).id(s)
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "sidebar.left").font(.system(size: 40)).foregroundColor(.secondary)
                                Text("Swipe from the left edge to pick a tag or album")
                                    .foregroundColor(.secondary).multilineTextAlignment(.center)
                            }.padding()
                        }
                    }
                    .navigationTitle(source?.title ?? "Mix Gallery")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button { setOpen(true) } label: { Image(systemName: "sidebar.left") }
                                .accessibilityIdentifier("toolbar-sidebar")
                        }
                        ToolbarItemGroup(placement: .navigationBarTrailing) {
                            if source != nil {
                                Menu {
                                    Picker("Thumbnails", selection: $shapeRaw) {
                                        ForEach(ThumbShape.allCases) { s in
                                            Label(s.title, systemImage: s.symbol).tag(s.rawValue)
                                        }
                                    }
                                } label: { Image(systemName: shape.symbol) }
                                    .accessibilityIdentifier("toolbar-shape")
                                if source?.supportsFilters == true {
                                    Button { showFilters = true } label: {
                                        Image(systemName: (source?.filter.isActive ?? false)
                                              ? "line.3.horizontal.decrease.circle.fill"
                                              : "line.3.horizontal.decrease.circle")
                                    }
                                    .accessibilityIdentifier("toolbar-filters")
                                }
                                Button { selecting.toggle() } label: {
                                    Image(systemName: selecting ? "checkmark.circle.fill" : "checkmark.circle")
                                }
                                .accessibilityIdentifier("toolbar-select")
                                Button { autoplay = true } label: { Image(systemName: "play.rectangle") }
                                    .accessibilityIdentifier("toolbar-slideshow")
                            }
                        }
                    }
                    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always),
                                prompt: "mix:ID  prompt:ID  name:text")
                    .onSubmit(of: .search) { runSearch() }
                }

                if open || dragX != 0 {
                    Color.black.opacity(0.35 * Double(1 - abs(x) / (w + 16)))
                        .ignoresSafeArea()
                        .onTapGesture { setOpen(false) }
                }

                SidebarView(current: source,
                            onPick: { s in source = s; selecting = false; setOpen(false) },
                            onSettings: { showSettings = true })
                    .frame(width: w)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .padding(.vertical, 10)
                    .offset(x: x)
                    .simultaneousGesture(dragGesture(closedX: closedX, base: base))

                if !open {
                    HStack {
                        Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold))
                            .frame(width: 26, height: 110)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                            .onTapGesture { setOpen(true) }
                            .gesture(dragGesture(closedX: closedX, base: base))
                            .accessibilityIdentifier("sidebar-handle")
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showFilters) {
            if let s = source {
                FilterSheet(source: s) { newSource in source = newSource }
            }
        }
        .onAppear { if server.isEmpty { showSettings = true } }
        .onOpenURL { handle($0) }
    }

    private func setOpen(_ v: Bool) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            open = v
            dragX = 0
        }
    }

    private func dragGesture(closedX: CGFloat, base: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                if abs(v.translation.width) > abs(v.translation.height) { dragX = v.translation.width }
            }
            .onEnded { v in
                let proj = min(0, max(closedX, base + v.predictedEndTranslation.width))
                setOpen(proj > closedX / 2)
            }
    }

    private func runSearch() {
        var t = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let known = ["mix:", "prompt:", "hash:", "name:"]
        if !known.contains(where: { t.lowercased().hasPrefix($0) }) { t = "name:" + t }
        source = Source(kind: .query, name: t)
    }

    private func handle(_ url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        func q(_ k: String) -> String? { c.queryItems?.first(where: { $0.name == k })?.value }
        let v3 = q("v3") == "1"
        switch c.host {
        case "pose": if let n = q("name") { source = Source(kind: .album, name: n, v3: v3) }
        case "label": if let n = q("name") { source = Source(kind: .label, name: n, pose: q("pose"), v3: v3) }
        case "search": if let s = q("q") { source = Source(kind: .query, name: s) }
        default: break
        }
    }
}
