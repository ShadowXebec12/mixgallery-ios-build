import SwiftUI

struct UnlabeledGroup: Decodable, Identifiable, Hashable {
    let pose: String
    let count: Int
    let sample: String?
    var id: String { pose }
}

struct UnlabeledResponse: Decodable {
    let groups: [UnlabeledGroup]
    let total: Int?
    let sources: [String]?
}

/// One Unlabeled folder album from GET /xalbums (the list lives on the PC: new albums show up
/// here without an app update).
struct XAlbum: Decodable, Identifiable, Hashable {
    let pose: String
    let count: Int
    let sample: String?
    let tab: String?
    let sub: String?
    var id: String { pose }
}

struct XTag: Decodable, Hashable {
    let tag: String
    let count: Int
}

struct XChar: Decodable, Hashable {
    let char: String
    let count: Int
}

struct XTagsResponse: Decodable {
    let tags: [XTag]
    var chars: [XChar]? = nil
}

/// The web gallery's Unlabeled tab: opens on a grid of the folder albums (API / Ditto 4.5 / Ditto v5 /
/// more); tapping one opens its images with the album, rating and pose dropdowns on top. The old
/// classifier groups are in the Pose menu.
struct UnlabeledTab: View {
    @AppStorage("unlabeledAlbum") private var albumName = "api char gens best riz"
    @AppStorage("unlabeledRated") private var rated = "unrated"
    @State private var albums: [XAlbum] = []
    @State private var tags: [XTag] = []
    @State private var groups: [UnlabeledGroup] = []
    @State private var tag = ""
    @State private var chars: [XChar] = []
    @State private var xchar = ""          // Album options > Character (#74 item 5)
    @State private var xlabel = ""         // Album options > Impaint/body
    @State private var source: Source = {
        var s = Source(kind: .xalbum, name: UserDefaults.standard.string(forKey: "unlabeledAlbum") ?? "api char gens best riz")
        s.rated = UserDefaults.standard.string(forKey: "unlabeledRated") ?? "unrated"
        return s
    }()
    @State private var err = ""
    @State private var showOptions = false
    @State private var showPosePicker = false
    @State private var showFilters = false
    @State private var xfilter = FilterState()   // Filters sheet picks for this album (chars, labels, fav, ...)
    /// #104: the filter rebuild() last made; any other change (a chip's x) is taken back into the picks
    @State private var lastBuilt: FilterState?
    @State private var path: [Source] = []
    @State private var showAlbum = false
    // pose labels drawer (layout B) for this album: sidebar button or left-edge swipe, filters in place
    @StateObject private var xpick = PosePick()
    @State private var drawerOpen = false

    private static let tabTitles: [(String, String)] = [("api", "API"), ("d45", "Ditto 4.5"), ("v5", "Ditto v5")]

    var body: some View {
        NavigationStack(path: $path) {
            albumGrid
                .navigationTitle("Unlabeled")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(isPresented: $showAlbum) { albumScreen }
                .navigationDestination(for: Source.self) { s in PushedSource(source: s) }
        }
        .task { await loadAlbums() }
        .onChange(of: albumName) { _ in tag = ""; xchar = ""; xlabel = ""; xfilter = FilterState(); xpick.tags = []; xpick.sub = nil; rebuild(); Task { await loadTags() } }
        .onChange(of: xpick.matchAll) { _ in if xpick.tags.count > 1 { rebuild() } }
        .onAppear { xpick.onApply = { _ in rebuild() } }
        .onChange(of: rated) { _ in rebuild(); Task { await loadTags() } }
        .onChange(of: tag) { _ in rebuild() }
        .onChange(of: xchar) { _ in rebuild() }
        .onChange(of: xlabel) { _ in rebuild() }
        // #104: the x on a filter chip edits the view's filter directly; without this the next rebuild
        // put the chip back from xfilter / Album options / the drawer
        .onChange(of: source.filter) { f in
            guard let b = lastBuilt, f != b else { return }
            var g = f
            g.labelOr = xfilter.labelOr        // rebuild() works the drawer's any/all out itself
            applyFilters(g)
        }
        .sheet(isPresented: $showOptions) { XAlbumOptionsSheet(chars: chars, xchar: $xchar, xlabel: $xlabel) }
        // here at the root like Album options: attached inside the pushed album screen it opened with
        // the lists as they were when the screen was pushed (empty: tags load after), so search found nothing
        .sheet(isPresented: $showPosePicker) {
            XPoseSearchSheet(album: albumName, rated: rated, tags: tags, chars: chars, groups: groups,
                             tag: $tag, xchar: $xchar) { g in
                path.append(Source(kind: .unlabeled, name: g.pose))
            }
        }
        .sheet(isPresented: $showFilters) { FilterSheet(source: source) { s in applyFilters(s.filter) } }
    }

    /// One folder album's images, with the album / rating / pose bar on top.
    private var albumScreen: some View {
        VStack(spacing: 0) {
            bar
            if !err.isEmpty {
                Text(err).font(.footnote).foregroundColor(.red).padding(.horizontal)
            }
            SourceView(source: $source,
                       onSidebar: { withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { drawerOpen = true } },
                       onFiltersTap: { showFilters = true })
        }
        .overlay { XAlbumPoseDrawer(album: albumName, pick: xpick, open: $drawerOpen) }
    }

    /// Start screen: every folder album as a card (sample + count), grouped like the web's tabs.
    private var albumGrid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.red) }
                if albums.isEmpty && err.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                let known = Set(Self.tabTitles.map { $0.0 })
                ForEach(Self.tabTitles, id: \.0) { t in
                    albumSection(t.1, albums.filter { ($0.tab ?? "more") == t.0 })
                }
                albumSection("More folders", albums.filter { !known.contains($0.tab ?? "more") })
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private func albumSection(_ title: String, _ list: [XAlbum]) -> some View {
        if !list.isEmpty {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(list) { a in
                    Button { open(a) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            PathThumb(path: a.sample)
                                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Text(a.sub ?? a.pose).font(.caption.weight(.semibold)).lineLimit(1)
                            Text(a.count.formatted() + " images").font(.caption2).foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("xa-card-" + a.pose)
                }
            }
        }
    }

    private func open(_ a: XAlbum) {
        if albumName != a.pose {
            albumName = a.pose      // onChange rebuilds the source and reloads the pose tags
        } else {
            rebuild()
        }
        showAlbum = true
    }

    private func rebuild() {
        var s = Source(kind: .xalbum, name: albumName)
        s.rated = rated
        s.pose = tag.isEmpty ? nil : tag
        s.filter = xfilter
        s.filter.chars = (xchar.isEmpty ? [] : [xchar]) + xfilter.chars.filter { $0 != xchar }
        // Album options Impaint/body label, then the drawer's poses (+ its framing / secondary sub-row),
        // then the Filters sheet's labels
        let own = (xlabel.isEmpty ? [] : [xlabel]) + xpick.tags + (xpick.sub.map { [$0] } ?? [])
        s.filter.include = own + xfilter.include.filter { !own.contains($0) }
        s.filter.labelOr = xfilter.labelOr
            || (xfilter.include.isEmpty && !xpick.matchAll && xpick.sub == nil && xlabel.isEmpty && xpick.tags.count > 1)
        s.filter.sort = source.filter.sort
        lastBuilt = s.filter
        source = s
    }

    /// Filters sheet Apply: picks that belong to Album options or the drawer stay there (removing one in the
    /// sheet turns it off there too), the rest is kept as this album's sheet filter.
    private func applyFilters(_ f: FilterState) {
        if !xchar.isEmpty && !f.chars.contains(xchar) { xchar = "" }
        if !xlabel.isEmpty && !f.include.contains(xlabel) { xlabel = "" }
        xpick.tags = xpick.tags.filter { f.include.contains($0) }
        if let sb = xpick.sub, !f.include.contains(sb) { xpick.sub = nil }
        let own = Set((xlabel.isEmpty ? [] : [xlabel]) + xpick.tags + (xpick.sub.map { [$0] } ?? []))
        var x = f
        x.chars.removeAll { $0 == xchar }
        x.include.removeAll { own.contains($0) }
        x.sort = ""
        xfilter = x
        source.filter.sort = f.sort
        rebuild()
    }

    // MARK: top bar: album, rating, pose, options

    private var bar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                albumMenu
                Menu {
                    Picker("Rating", selection: $rated) {
                        Text("Unrated").tag("unrated")
                        Text("Rated").tag("rated")
                        Text("5 stars").tag("5")
                        Text("All").tag("all")
                    }
                } label: { pill(ratedTitle + " ▾", on: rated != "all") }
                .accessibilityIdentifier("xa-rated")
                poseMenu
                Button { showOptions = true } label: { pill("Album ▾", on: false) }
                    .accessibilityIdentifier("xa-options")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .background(Color(white: 0.07))
    }

    private var ratedTitle: String {
        switch rated { case "rated": return "Rated"; case "5": return "5 stars"; case "all": return "All"; default: return "Unrated" }
    }

    private var albumMenu: some View {
        Menu {
            ForEach(Self.tabTitles, id: \.0) { t in
                Section(t.1) {
                    ForEach(albums.filter { ($0.tab ?? "more") == t.0 }) { a in albumButton(a) }
                }
            }
            let known = Set(Self.tabTitles.map { $0.0 })
            let more = albums.filter { !known.contains($0.tab ?? "more") }
            if !more.isEmpty {
                Menu("More folders") { ForEach(more) { a in albumButton(a) } }
            }
        } label: {
            pill((albums.first { $0.pose == albumName }.map { label($0) } ?? albumName) + " ▾", on: true)
        }
        .accessibilityIdentifier("xa-album")
    }

    private func label(_ a: XAlbum) -> String {
        let tab = Self.tabTitles.first { $0.0 == a.tab }?.1 ?? ""
        return [tab, a.sub ?? a.pose].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func albumButton(_ a: XAlbum) -> some View {
        Button {
            albumName = a.pose
        } label: {
            if a.pose == albumName {
                Label("\(a.sub ?? a.pose)  \(a.count.formatted())", systemImage: "checkmark")
            } else {
                Text("\(a.sub ?? a.pose)  \(a.count.formatted())")
            }
        }
    }

    /// Pose ▾: a searchable sheet (was a plain menu: 100+ pose tags and characters could not be searched).
    private var poseMenu: some View {
        Button { showPosePicker = true } label: {
            let t = [tag.isEmpty ? "Pose: all" : "Pose: " + tag, xchar].filter { !$0.isEmpty }.joined(separator: " · ")
            pill(t + " ▾", on: !tag.isEmpty || !xchar.isEmpty)
        }
        .accessibilityIdentifier("xa-pose")
    }

    private func pill(_ t: String, on: Bool) -> some View {
        Text(t)
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(on ? Color.blue : Color.white.opacity(0.12), in: Capsule())
            .foregroundColor(.white)
    }

    // MARK: loading

    private func loadAlbums() async {
        do {
            albums = try await API.get([XAlbum].self, "/xalbums")
            if !albums.isEmpty && !albums.contains(where: { $0.pose == albumName }) { albumName = albums[0].pose }
            err = ""
        } catch {
            err = error.localizedDescription
        }
        if source.name != albumName || source.rated != rated { rebuild() }
        await loadTags()
        if let r = try? await API.get(UnlabeledResponse.self, "/unlabeled") {
            groups = r.groups.sorted { $0.count > $1.count }
        }
    }

    private func loadTags() async {
        let name = albumName
        if let r = try? await API.get(XTagsResponse.self, "/xtags", ["name": name, "rated": rated]), name == albumName {
            tags = r.tags
            chars = r.chars ?? []
        }
    }
}

/// Album ▾: background scan for new images (/xworker) and the tile look for this tab.
struct XAlbumOptionsSheet: View {
    var chars: [XChar] = []
    @Binding var xchar: String
    @Binding var xlabel: String
    @ObservedObject private var groups = LabelGroups.shared
    @AppStorage("thumbShape") private var shapeRaw = ThumbShape.tall.rawValue
    @AppStorage("tileButtons") private var tileButtons = false
    @State private var mode = "auto"
    @State private var interval = 200
    @State private var threads = 1
    @State private var status = ""
    @State private var err = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                // same as the web Album options: character and impaint/body for this album (#74 item 5)
                Section("This album") {
                    NavigationLink {
                        XCharSearchList(chars: chars, xchar: $xchar)
                    } label: {
                        LabeledContent("Character", value: xchar.isEmpty ? "All (\(chars.count))" : xchar)
                    }
                    Picker("Impaint/body", selection: $xlabel) {
                        Text("All impaint/body").tag("")
                        ForEach((groups.tabs.first { $0.0 == "Inpaint" }?.1 ?? []) + (groups.tabs.first { $0.0 == "Body" }?.1 ?? []),
                                id: \.self) { l in Text(l).tag(l) }
                    }
                }
                Section("Tiles") {
                    Picker("Shape", selection: $shapeRaw) {
                        ForEach(ThumbShape.allCases) { s in Text(s.title).tag(s.rawValue) }
                    }
                    Toggle("Card buttons", isOn: $tileButtons)
                }
                Section {
                    Picker("Mode", selection: $mode) {
                        Text("Automatic").tag("auto")
                        Text("Manual").tag("manual")
                    }
                    Stepper("Every \(interval) min", value: $interval, in: 10...1440, step: 10)
                    Stepper("Threads: \(threads)", value: $threads, in: 1...4)
                    Button("Save scan settings") { Task { await save(run: false) } }
                    Button("Scan for new images now") { Task { await save(run: true) } }
                    if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
                    if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.red) }
                } header: {
                    Text("New-image scan (on the PC)")
                }
            }
            .navigationTitle("Album options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { await groups.load(); await load() }
    }

    private func load() async {
        guard let any = try? await API.getAny("/xworker"), let d = any as? [String: Any] else { return }
        if let c = d["cfg"] as? [String: Any] {
            mode = (c["mode"] as? String) ?? "auto"
            interval = (c["interval_min"] as? NSNumber)?.intValue ?? 200
            threads = (c["threads"] as? NSNumber)?.intValue ?? 1
        }
        if let s = d["status"] as? [String: Any] {
            let running = (s["running"] as? Bool) ?? false
            let new = (s["last_new"] as? NSNumber)?.intValue ?? 0
            status = running ? "Scanning now..." : "Last scan found \(new) new image(s)"
        }
    }

    private func save(run: Bool) async {
        var body: [String: Any] = ["mode": mode, "interval_min": interval, "threads": threads]
        if run { body["run"] = true }
        do {
            try await API.postJSON("/xworker", body)
            err = ""
            status = run ? "Scan started" : "Saved"
        } catch {
            err = error.localizedDescription
        }
    }
}

/// Unlabeled album drawer: the pose labels of THIS album (layout B), picks filter the album in place.
/// Opens from the sidebar button or a swipe in from the left edge (HashPhotos style).
struct XAlbumPoseDrawer: View {
    let album: String
    @ObservedObject var pick: PosePick
    @Binding var open: Bool
    @State private var rows: [PoseBase] = []
    @State private var query = ""
    @State private var err = ""
    @State private var dragX: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width * 0.84, 360)
            let closedX = -(w + 16)
            let x = min(0, max(closedX, (open ? 0 : closedX) + dragX))
            ZStack(alignment: .leading) {
                if open || dragX != 0 {
                    Color.black.opacity(0.35 * Double(1 - abs(x) / (w + 16)))
                        .ignoresSafeArea()
                        .onTapGesture { setOpen(false) }
                }
                if open || dragX != 0 {
                    panel
                        .frame(width: w)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .padding(.vertical, 10)
                        .offset(x: x)
                        .simultaneousGesture(drag(closedX))
                }
                if !open {
                    // left-edge strip: swipe right to pull the drawer in
                    Color.clear.frame(width: 18).contentShape(Rectangle())
                        .gesture(drag(closedX))
                        .accessibilityIdentifier("xa-drawer-edge")
                }
            }
        }
        .task(id: album) { await load() }
    }

    private var panel: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Pose labels").font(.headline)
                Spacer()
                Button("Clear") { pick.clear() }.font(.footnote).disabled(pick.tags.isEmpty)
                    .accessibilityIdentifier("xa-drawer-clear")
            }
            .padding(.horizontal, 16).padding(.top, 14)
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Search poses", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 14)
            Picker("Match", selection: $pick.matchAll) {
                Text("Match any").tag(false)
                Text("Match all").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            if !err.isEmpty { Text(err).font(.footnote).foregroundColor(.secondary) }
            List {
                let shown = rows.filter { $0.matches(query) }
                if shown.isEmpty {
                    Text(rows.isEmpty && err.isEmpty ? "Loading labels..." : "No matching labels")
                        .font(.footnote).foregroundColor(.secondary).listRowBackground(Color.clear)
                }
                PoseBaseRows(rows: shown, pick: pick, showHide: false, query: query)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .accessibilityIdentifier("xa-drawer")
    }

    private func load() async {
        let key = album
        rows = []
        do {
            let r = try await API.get([PoseBase].self, "/pose_base", ["xa": key])
            if key == album { rows = r; err = "" }
        } catch {
            err = "Labels unavailable: " + error.localizedDescription
        }
    }

    private func setOpen(_ v: Bool) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) { open = v; dragX = 0 }
    }

    private func drag(_ closedX: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) { dragX = v.translation.width } }
            .onEnded { v in
                if abs(v.translation.width) <= abs(v.translation.height) { setOpen(open); return }
                let proj = min(0, max(closedX, (open ? 0 : closedX) + v.predictedEndTranslation.width))
                setOpen(proj > closedX / 2)
            }
    }
}


/// Unlabeled album Pose ▾ sheet: one search box over the album's pose tags, characters and the old
/// classifier groups. Tap a pose / character to filter the album (tap the picked one again to clear).
struct XPoseSearchSheet: View {
    let album: String
    let rated: String
    @State var tags: [XTag]
    @State var chars: [XChar]
    @State var groups: [UnlabeledGroup]
    @Binding var tag: String
    @Binding var xchar: String
    let openGroup: (UnlabeledGroup) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    init(album: String, rated: String, tags: [XTag], chars: [XChar], groups: [UnlabeledGroup],
         tag: Binding<String>, xchar: Binding<String>, openGroup: @escaping (UnlabeledGroup) -> Void) {
        self.album = album
        self.rated = rated
        _tags = State(initialValue: tags)
        _chars = State(initialValue: chars)
        _groups = State(initialValue: groups)
        _tag = tag
        _xchar = xchar
        self.openGroup = openGroup
    }

    /// The sheet asks for this album's pose tags / characters itself when it opens: the copies handed
    /// in by the album screen could be empty (simulator test: "Nothing matches" for a pose the album has).
    private func load() async {
        if let r = try? await API.get(XTagsResponse.self, "/xtags", ["name": album, "rated": rated]) {
            tags = r.tags
            chars = r.chars ?? []
        }
        if groups.isEmpty, let r = try? await API.get(UnlabeledResponse.self, "/unlabeled") {
            groups = r.groups.sorted { $0.count > $1.count }
        }
    }

    private func hit(_ s: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || s.localizedCaseInsensitiveContains(q)
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    Button { tag = ""; dismiss() } label: { row("All poses", nil, on: tag.isEmpty) }
                }
                let ts = tags.filter { hit($0.tag) }
                if !ts.isEmpty {
                    Section("Pose tags in this album") {
                        ForEach(ts, id: \.tag) { t in
                            Button { tag = tag == t.tag ? "" : t.tag; dismiss() } label: { row(t.tag, t.count, on: tag == t.tag) }
                        }
                    }
                }
                let cs = chars.filter { hit($0.char) }
                if !cs.isEmpty {
                    Section("Characters in this album") {
                        ForEach(cs, id: \.char) { c in
                            Button { xchar = xchar == c.char ? "" : c.char; dismiss() } label: { row(c.char, c.count, on: xchar == c.char) }
                        }
                    }
                }
                let gs = groups.filter { hit($0.pose) }
                if !gs.isEmpty {
                    Section("Classifier groups (no label yet)") {
                        ForEach(gs) { g in
                            Button { dismiss(); openGroup(g) } label: { row(g.pose, g.count, on: false) }
                        }
                    }
                }
                if !query.isEmpty && ts.isEmpty && cs.isEmpty && gs.isEmpty {
                    Text("Nothing matches \"\(query)\"").foregroundColor(.secondary)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search poses and characters")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle("Pose / character")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !tag.isEmpty || !xchar.isEmpty { Button("Clear") { tag = ""; xchar = ""; dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func row(_ title: String, _ count: Int?, on: Bool) -> some View {
        HStack {
            Text(title).foregroundColor(.primary)
            Spacer()
            if let n = count { Text(n.formatted()).foregroundColor(.secondary) }
            if on { Image(systemName: "checkmark").foregroundColor(.accentColor) }
        }
        .contentShape(Rectangle())
    }
}

/// Album options > Character: searchable list (was a plain picker).
struct XCharSearchList: View {
    let chars: [XChar]
    @Binding var xchar: String
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if query.isEmpty {
                Button { xchar = ""; dismiss() } label: {
                    HStack { Text("All characters (\(chars.count))").foregroundColor(.primary); Spacer(); if xchar.isEmpty { Image(systemName: "checkmark") } }
                }
            }
            ForEach(chars.filter { query.isEmpty || $0.char.localizedCaseInsensitiveContains(query) }, id: \.char) { c in
                Button { xchar = c.char; dismiss() } label: {
                    HStack {
                        Text(c.char).foregroundColor(.primary)
                        Spacer()
                        Text(c.count.formatted()).foregroundColor(.secondary)
                        if xchar == c.char { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search characters")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle("Character")
    }
}
