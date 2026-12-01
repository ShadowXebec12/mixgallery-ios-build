import SwiftUI
import UIKit

// MARK: - Mix cards (the web gallery's v4.5 / v3 / v5 mix tabs)

struct MixCard: Decodable, Identifiable, Hashable {
    let id: String
    let rank: Int
    let count: Int
    let family: String
    let name: String
    let block: String
    let images: [String]
    let test: Bool

    enum K: String, CodingKey { case id, rank, count, family, name, block, images, test }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        func int(_ k: K) -> Int {
            if let v = try? c.decode(Int.self, forKey: k) { return v }
            if let s = try? c.decode(String.self, forKey: k) { return Int(s) ?? 0 }
            return 0
        }
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        id = (try? c.decode(String.self, forKey: .id)) ?? name
        rank = int(.rank)
        count = int(.count)
        family = (try? c.decode(String.self, forKey: .family)) ?? ""
        block = (try? c.decode(String.self, forKey: .block)) ?? ""
        images = (try? c.decode([String].self, forKey: .images)) ?? []
        test = (try? c.decode(Bool.self, forKey: .test)) ?? false
    }
}

struct MixNote: Decodable, Hashable {
    var tags: [String]
    var note: String

    enum K: String, CodingKey { case tags, note }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        tags = (try? c.decode([String].self, forKey: .tags)) ?? []
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
    }
}

struct MixCardsFile: Decodable {
    let mixes: [MixCard]
    let families: [String]?
}

@MainActor
final class MixCardsStore: ObservableObject {
    static let shared = MixCardsStore()
    @Published var mixes: [MixCard] = []
    @Published var families: [String] = []
    @Published var loading = false
    @Published var error: String?
    /// pose-diverse sample order per mix name (GET /mix_covers): front, back, then other poses
    @Published var covers: [String: [Int]] = [:]
    /// true once /mix_covers answered for the version on screen; cards wait for it, so each cover
    /// is fetched once instead of first-6 then again in the pose-diverse order
    @Published var coversReady = false
    /// your mix notes and style tags (GET /mix_tags), key "<version>|<mix name>"
    @Published var notes: [String: MixNote] = [:]
    private var cache: [String: MixCardsFile] = [:]
    /// version the screen asked for last; a slower load for another version is dropped (issue 55)
    private var want = ""

    func resetCovers() { coversReady = false }

    /// #101: every v4.5 image with this mix id: the search index across all albums (the mix chip's
    /// Everywhere view), which also takes the ids a stale card's images carry now. /idsearch read only
    /// hash_db's pose-album images, so many cards opened with 0 images.
    static func everyImage(_ id: String, col: String? = nil) -> Source {
        var f = FilterState()
        f.mixes = [id]
        return Source(kind: .global, name: "", col: col, filter: f)
    }

    func loadExtras(_ version: String) async {
        if let c = try? await API.get([String: [Int]].self, "/mix_covers", ["v": version]) { covers = c }
        coversReady = true
        if let t = try? await API.get([String: MixNote].self, "/mix_tags") { notes = t }
    }

    func note(_ version: String, _ name: String) -> MixNote? { notes[version + "|" + name] }

    /// Up to 6 images for the 3x2 card mosaic, in the server's pose-diverse order.
    func mosaic(_ m: MixCard) -> [String] {
        guard let order = covers[m.name] else { return Array(m.images.prefix(6)) }
        return order.prefix(6).compactMap { $0 < m.images.count ? m.images[$0] : nil }
    }

    /// The web's one-request card cover: the server joins the 6 cached thumbs into one webp.
    func mosaicURL(_ m: MixCard) -> URL? {
        let ps = mosaic(m)
        guard coversReady, !ps.isEmpty else { return nil }
        return API.urlItems("/mosaic", ps.map { ("p", $0) })
    }

    /// Every sample in the server's cover order: other folders first, bad / average folders last (#86).
    func ordered(_ m: MixCard) -> [String] {
        guard let order = covers[m.name], order.count == m.images.count else { return m.images }
        return order.compactMap { $0 < m.images.count ? m.images[$0] : nil }
    }

    static func file(_ version: String) -> String {
        switch version {
        case "v3": return "/mixes_v3.json"
        case "v5": return "/mixes_v5.json"
        case "v4": return "/mixes_v4.json"
        case "v45c": return "/mixes_v45c.json"
        default: return "/mixes.json"
        }
    }

    /// #101: the last list of each version is kept on disk, so the cards show at once on the next
    /// open while the fresh list loads (then it replaces them)
    private static func diskFile(_ version: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mixcards_" + version + ".json")
    }

    private static func decode(_ data: Data) async throws -> MixCardsFile {
        // several MB of JSON: decode off the main thread
        try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(MixCardsFile.self, from: data)
        }.value
    }

    /// #107 Prompt info > Mix card: the card with this mix id, without touching what the Mixes tab shows.
    /// `versions` in order; the list in memory, then the saved one, then the server.
    func find(_ id: String, versions: [String]) async -> (MixCard, String)? {
        for v in versions {
            if let hit = cache[v]?.mixes.first(where: { $0.id == id }) { return (hit, v) }
        }
        for v in versions where cache[v] == nil {
            if let old = try? Data(contentsOf: Self.diskFile(v)), let f = try? await Self.decode(old),
               let hit = f.mixes.first(where: { $0.id == id }) { return (hit, v) }
        }
        for v in versions where cache[v] == nil {
            guard let u = API.url(Self.file(v)), let (data, resp) = try? await URLSession.shared.data(from: u),
                  (resp as? HTTPURLResponse)?.statusCode == 200, let f = try? await Self.decode(data) else { continue }
            try? data.write(to: Self.diskFile(v), options: .atomic)
            if let hit = f.mixes.first(where: { $0.id == id }) { return (hit, v) }
        }
        return nil
    }

    func load(_ version: String) async {
        want = version
        if let hit = cache[version] {
            mixes = hit.mixes
            families = hit.families ?? []
            return
        }
        guard let u = API.url(Self.file(version)) else { error = "Set the server address in Settings"; return }
        error = nil
        let disk = Self.diskFile(version)
        var shownOld = false
        if let old = try? Data(contentsOf: disk), let parsed = try? await Self.decode(old) {
            guard want == version else { return }
            mixes = parsed.mixes
            families = parsed.families ?? []
            shownOld = true
        }
        loading = !shownOld
        defer { loading = false }
        do {
            let (data, resp) = try await URLSession.shared.data(from: u)
            if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw URLError(.badServerResponse) }
            let parsed = try await Self.decode(data)
            guard want == version else { return }   // picker moved on: don't show this version's mixes
            cache = [version: parsed]      // keep only the version on screen in memory
            mixes = parsed.mixes
            families = parsed.families ?? []
            try? data.write(to: disk, options: .atomic)
        } catch {
            guard want == version else { return }
            if shownOld { return }         // keep the saved list on screen
            self.error = error.localizedDescription
            mixes = []
            families = []
        }
    }
}

/// A card cover from /mosaic (one request per card), through the shared memory cache.
struct MosaicImage: View {
    let url: URL?
    @State private var img: UIImage?

    var body: some View {
        // the fill image sits in an overlay and is clipped, so it can't grow past its tile (#74 item 16)
        Color.white.opacity(0.08)
            .overlay { if let img = img { Image(uiImage: img).resizable().scaledToFill() } }
            .clipped()
        .task(id: url) {
            guard let u = url else { img = nil; return }
            if let hit = ImageLoader.shared.cached(u) { img = hit; return }
            img = nil
            ImageLoader.shared.load(u) { i in img = i }
        }
    }
}

/// A thumbnail for any image path, through the shared cache.
struct PathThumb: View {
    let path: String?
    @State private var img: UIImage?

    var body: some View {
        Color.white.opacity(0.08)
            .overlay { if let img = img { Image(uiImage: img).resizable().scaledToFill() } }
            .clipped()
        .onAppear {
            guard img == nil, let p = path, let u = API.url("/thumb", ["p": p]) else { return }
            ImageLoader.shared.load(u) { i in img = i }
        }
    }
}

struct MixCardsScreen: View {
    let onOpen: (Source) -> Void

    @AppStorage("mixCardsVersion") private var version = "v45"
    @State private var family = ""
    @AppStorage("mixCardsSort") private var sortMode = "used"    // used | name | style (#74 item 13)
    @State private var favOnly = false
    @State private var testOnly = false
    @State private var query = ""
    @State private var detail: MixCard?
    @State private var note = ""
    @State private var pagerMixes: [MixCard] = []
    @State private var pagerStart = 0
    @State private var showPager = false
    @State private var editing: MixCard?
    @State private var styleFor: MixCard?
    // web "Select": pick cards, then tag / style label / mix replace them together
    @State private var selecting = false
    @State private var selected = Set<String>()     // "<version>|<mix name>", the /mix_tags key
    @State private var tagText = ""
    @State private var prefetchedTo = PrefetchMark()
    @AppStorage("mixCardsCols") private var cols = 2          // #86: cards per row, 1-5
    @State private var styleFilter = ""                        // #86: one style label (your mix tags)
    @ObservedObject private var groups = LabelGroups.shared
    @ObservedObject private var catalog = LabelCatalog.shared
    @ObservedObject private var store = MixCardsStore.shared
    @ObservedObject private var ratings = RatingsStore.shared

    private var isV3: Bool { version == "v3" }
    /// v4 / v4.5 curated cards open their images through the v4.5 routes with col=
    private var col: String? { version == "v4" || version == "v45c" ? version : nil }
    /// /mix_tags keys say v4.5 where the card picker says v45
    private var noteVer: String { version == "v45" ? "v4.5" : version }

    private var shown: [MixCard] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var list = store.mixes.filter { m in
            if m.test != testOnly { return false }
            if !family.isEmpty && m.family != family { return false }
            if favOnly && !ratings.isFavMix(m.name, v3: isV3) { return false }
            // search covers your mix notes and tags too (#56)
            let n = store.note(noteVer, m.name)
            if !styleFilter.isEmpty && !(n?.tags ?? []).contains(where: { $0.lowercased() == styleFilter.lowercased() }) {
                return false
            }
            let extra = ((n?.note ?? "") + " " + (n?.tags.joined(separator: " ") ?? "")).lowercased()
            if !q.isEmpty && !(m.name.lowercased().contains(q) || m.block.lowercased().contains(q) || m.id.lowercased().contains(q)
                               || extra.contains(q)) { return false }
            return true
        }
        switch sortMode {
        case "name":
            list.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        case "style":
            // by your style tags / style labels (A-Z), mixes without one last, most used first inside
            func key(_ m: MixCard) -> String {
                (store.note(noteVer, m.name)?.tags ?? []).map { $0.lowercased() }.sorted().joined(separator: ",")
            }
            list.sort { a, b in
                let ka = key(a), kb = key(b)
                if ka.isEmpty != kb.isEmpty { return !ka.isEmpty }
                if ka != kb { return ka < kb }
                return a.count > b.count
            }
        default:
            list.sort { $0.count > $1.count }
        }
        return list
    }

    /// #86: the Style group of label_groups.txt, in file order (was a "contains style" guess that
    /// listed pose labels like "standing sex doggystyle")
    private var styleLabels: [String] {
        let g = groups.fileGroups["Style"] ?? []
        return g.isEmpty ? catalog.names.filter { ViewerVC.isStyleLabel($0) } : g
    }

    private var gridCols: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: min(5, max(1, cols)))
    }

    /// #86: controls stay pinned above the cards instead of scrolling away
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Version", selection: $version) {
                Text("v4.5").tag("v45")
                Text("4.5c").tag("v45c")
                Text("v4").tag("v4")
                Text("v5").tag("v5")
                Text("v3").tag("v3")
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .accessibilityIdentifier("mixcards-version")

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Artist, mix text, note or style label", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    .submitLabel(.search)
                    .accessibilityIdentifier("mixcards-search")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Menu {
                        Button("All families") { family = "" }
                        ForEach(store.families.prefix(300), id: \.self) { f in Button(f) { family = f } }
                    } label: {
                        chip(family.isEmpty ? "Family" : family, "square.stack.3d.up", on: !family.isEmpty)
                    }
                    Menu {
                        Button("Any style") { styleFilter = "" }
                        ForEach(styleLabels, id: \.self) { s in
                            Button { styleFilter = s } label: {
                                if styleFilter == s { Label(s, systemImage: "checkmark") } else { Text(s) }
                            }
                        }
                    } label: {
                        chip(styleFilter.isEmpty ? "Style" : styleFilter, "paintbrush", on: !styleFilter.isEmpty)
                    }
                    .accessibilityIdentifier("mixcards-style")
                    Menu {
                        Picker("Sort", selection: $sortMode) {
                            Text("Most used").tag("used")
                            Text("Name").tag("name")
                            Text("Style").tag("style")
                        }
                    } label: {
                        chip(sortMode == "name" ? "Name" : sortMode == "style" ? "Style sort" : "Most used",
                             "arrow.up.arrow.down", on: false)
                    }
                    Menu {
                        Picker("Columns", selection: $cols) {
                            ForEach(1...5, id: \.self) { n in Text("\(n) per row").tag(n) }
                        }
                    } label: {
                        chip("\(cols) cols", "square.grid.3x2", on: false)
                    }
                    .accessibilityIdentifier("mixcards-cols")
                    Button { testOnly.toggle() } label: { chip("Test", "flask", on: testOnly) }
                        .accessibilityIdentifier("mixcards-test")
                    Button { favOnly.toggle() } label: { chip("Favs", "heart", on: favOnly) }
                    Button { selecting.toggle() } label: { chip("Select", "checkmark.circle", on: selecting) }
                        .accessibilityIdentifier("mixcards-select")
                }
                .buttonStyle(.plain)
            }
            Text("\(shown.count.formatted()) mixes").font(.caption2).foregroundColor(.secondary)
                .accessibilityIdentifier("mixcards-count")
        }
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8)
        .background(.bar)
    }

    private func chip(_ text: String, _ icon: String, on: Bool) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundColor(on ? .white : .primary)
            .background(on ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if store.loading { ProgressView("Loading mixes...") }
                if let e = store.error { Text(e).font(.footnote).foregroundColor(.secondary) }
                if !note.isEmpty { Text(note).font(.footnote).foregroundColor(.secondary) }
                let list = shown

                LazyVGrid(columns: gridCols, alignment: .leading, spacing: 10) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                        card(m).onAppear { prefetchCovers(list, after: i) }
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .navigationTitle("Mix cards")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { if selecting { selectBar } }
        .onChange(of: selecting) { on in if !on { selected = [] } }
        .task(id: version) {
            family = ""
            selected = []
            store.resetCovers()
            // #101: the card list and the cover order load side by side (covers waited for the list)
            async let list: Void = store.load(version)
            async let extras: Void = store.loadExtras(version)
            _ = await (list, extras)
            await ratings.refresh()
            await catalog.load(v3: false)
            await groups.loadFile()
        }
        .sheet(item: $editing) { m in
            MixNoteSheet(key: noteVer + "|" + m.name, start: store.note(noteVer, m.name)?.note ?? "") {
                Task { await store.loadExtras(version) }
            }
        }
        .sheet(item: $styleFor) { m in
            MixStyleSheet(key: noteVer + "|" + m.name, have: store.note(noteVer, m.name)?.tags ?? []) {
                Task { await store.loadExtras(version) }
            }
        }
        .sheet(item: $detail) { m in
            MixDetailSheet(mix: m, isV3: isV3, isV5: version == "v5", col: col, note: store.note(noteVer, m.name)) { s in
                detail = nil
                onOpen(s)
            }
        }
        .navigationDestination(isPresented: $showPager) {
            MixPager(mixes: pagerMixes, start: pagerStart, isV3: isV3, isV5: version == "v5", col: col)
        }
    }

    /// Tapping a card goes straight to that mix's images; from there you can swipe to the next mix.
    private func openImages(_ m: MixCard) {
        let list = shown
        pagerMixes = list
        pagerStart = list.firstIndex { $0.id == m.id && $0.rank == m.rank } ?? 0
        showPager = true
    }

    private func card(_ m: MixCard) -> some View {
        let fav = ratings.isFavMix(m.name, v3: isV3)
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                MosaicImage(url: store.mosaicURL(m))
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        if selecting && selected.contains(key(m)) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.accentColor, lineWidth: 4)
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 30))
                                .foregroundColor(.accentColor).background(Circle().fill(.white))
                        }
                    }
                if cols >= 3 {      // narrow cards: everything in "..." so the buttons fit
                    moreMenu(m, compact: true).buttonStyle(.plain).padding(4)
                } else {
                HStack(spacing: 6) {
                    Button { detail = m } label: {
                        Image(systemName: "info").font(.system(size: 13, weight: .semibold))
                            .frame(width: 28, height: 28).background(Color.black.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel("Mix details")
                    .accessibilityIdentifier("mixinfo-" + m.id)
                    Button { Clip.copy(m.block); note = "Copied mix text of #\(m.rank)" } label: {
                        Image(systemName: "doc.on.doc").font(.system(size: 13, weight: .semibold))
                            .frame(width: 28, height: 28).background(Color.black.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel("Copy mix text")
                    Button { toggleFav(m) } label: {
                        Image(systemName: fav ? "heart.fill" : "heart").font(.system(size: 14, weight: .semibold))
                            .foregroundColor(fav ? .pink : .white)
                            .frame(width: 28, height: 28).background(Color.black.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel(fav ? "Remove favorite" : "Favorite")
                    moreMenu(m)
                }
                .buttonStyle(.plain)
                .padding(6)
                }
            }
            // Fixed caption height: a free-growing caption gives every cell a different height and
            // LazyVGrid then staggers the rows, which is what made the cards look broken.
            // #86: tapping the title opens the mix (text, id, note) instead of the images
            Text("#\(m.rank) " + m.name)
                .font(cols >= 3 ? .caption2 : .caption).lineLimit(2).truncationMode(.tail)
                .frame(height: cols >= 3 ? 26 : 30, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { if selecting { toggleSel(m) } else { detail = m } }
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("mixtitle-" + m.id)
            Text("\(m.count.formatted()) imgs · \(m.images.count) samples").font(.caption2).foregroundColor(.secondary)
                .lineLimit(1)
            if let n = store.note(noteVer, m.name), !(n.note.isEmpty && n.tags.isEmpty) {
                Text(([n.note] + n.tags).filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption2).foregroundColor(.blue).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { if selecting { toggleSel(m) } else { openImages(m) } }
        .onLongPressGesture(minimumDuration: 0.5) {      // phone: long-press a card to start selecting
            if !selecting { selecting = true }
            toggleSel(m)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mixcard-" + m.id)
    }

    // MARK: select mode (web mixBatchBar)

    private func key(_ m: MixCard) -> String { noteVer + "|" + m.name }

    private func toggleSel(_ m: MixCard) {
        let k = key(m)
        if selected.contains(k) { selected.remove(k) } else { selected.insert(k) }
    }

    private var selectedMixes: [MixCard] { store.mixes.filter { selected.contains(key($0)) } }

    private var styleChoices: [String] {
        let top = ["best riz style", "main styles", "test style", "realistic style",
                   "AI-generated style", "fellatrix style", "manga style", "riz style"]
        if !(groups.fileGroups["Style"] ?? []).isEmpty { return styleLabels }   // #86: label_groups.txt
        let low = Set(top.map { $0.lowercased() })
        let rest = catalog.names.filter { ViewerVC.isStyleLabel($0) && !low.contains($0.lowercased()) }.sorted()
        return top + rest
    }

    private var selectBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text("\(selected.count) selected").font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("mixsel-count")
                Spacer()
                Button("All shown") { for m in shown { selected.insert(key(m)) } }
                Button("Done") { selecting = false }.font(.body.weight(.semibold))
            }
            HStack(spacing: 8) {
                TextField("tag name", text: $tagText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                Button("Add") { batchTags(remove: false) }.buttonStyle(.borderedProminent)
                Button("Remove") { batchTags(remove: true) }.buttonStyle(.bordered)
            }
            HStack(spacing: 8) {
                Menu {
                    ForEach(styleChoices, id: \.self) { s in Button(s) { batchStyle(s) } }
                } label: {
                    Label("Style label", systemImage: "paintbrush").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button { batchReplace() } label: {
                    Label("Mix replace", systemImage: "arrow.2.squarepath").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .font(.footnote)
        .padding(12)
        .background(.ultraThinMaterial)
    }

    private func batchTags(remove: Bool) {
        let tags = tagText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !tags.isEmpty, !selected.isEmpty else { note = tags.isEmpty ? "Type a tag name" : "Select mixes first"; return }
        let keys = Array(selected), n = keys.count
        Task { @MainActor in
            do {
                try await API.postJSON("/mix_tags", ["keys": keys, remove ? "remove" : "add": tags])
                note = (remove ? "Removed from " : "Tagged ") + "\(n)"
                await store.loadExtras(version)
            } catch { note = "Tagging failed: " + error.localizedDescription }
        }
    }

    private func batchStyle(_ s: String) {
        guard !selected.isEmpty else { note = "Select mixes first"; return }
        let keys = Array(selected), n = keys.count
        Task { @MainActor in
            do {
                try await API.postJSON("/mix_tags", ["keys": keys, "add": [s]])
                note = "Labeled \(n) \"\(s)\""
                await store.loadExtras(version)
            } catch { note = "Style label failed: " + error.localizedDescription }
        }
    }

    /// Selective mix replace: each mix goes to its own model's list (v4.5 tab -> v4.5, v5 tab -> v5).
    private func batchReplace() {
        let ms = selectedMixes
        guard !ms.isEmpty else { note = "Select mixes first"; return }
        guard version == "v45" || version == "v5" else { note = "Mix replace is v4.5 / v5 only"; return }
        let account = version == "v5" ? "v5" : "default"
        Task { @MainActor in
            var ok = 0
            for m in ms {
                if (try? await API.postJSON("/chargen", ["cmd": "mixfallback", "account": account,
                                                         "args": ["action": "add", "text": m.block, "name": m.name]])) != nil { ok += 1 }
            }
            note = "Added \(ok) of \(ms.count) to selective replace " + (account == "v5" ? "v5" : "v4.5")
        }
    }

    /// Load the covers of the next dozen cards before they scroll in (each one once).
    private func prefetchCovers(_ list: [MixCard], after i: Int) {
        guard store.coversReady else { return }
        let sig = version + "|" + String(list.count) + "|" + (list.first?.id ?? "")
        if prefetchedTo.sig != sig { prefetchedTo.sig = sig; prefetchedTo.upTo = -1 }
        let end = min(list.count, i + 13)
        var j = max(i + 1, prefetchedTo.upTo + 1)
        while j < end {
            if let u = store.mosaicURL(list[j]) { ImageLoader.shared.prefetch(u) }
            j += 1
        }
        prefetchedTo.upTo = max(prefetchedTo.upTo, end - 1)
    }

    /// 3x2 mosaic of pose-diverse samples (one image while the order is loading).
    private func mosaic(_ m: MixCard) -> some View {
        let imgs = store.mosaic(m)
        return GeometryReader { g in
            let w = (g.size.width - 2) / 3, h = (g.size.height - 1) / 2
            VStack(spacing: 1) {
                ForEach(0..<2, id: \.self) { r in
                    HStack(spacing: 1) {
                        ForEach(0..<3, id: \.self) { c in
                            let i = r * 3 + c
                            PathThumb(path: i < imgs.count ? imgs[i] : nil)
                                .frame(width: w, height: h)
                                .clipped()
                        }
                    }
                }
            }
        }
    }

    /// Card "..." (#59, #40): style label, selective replace for v4.5 / v5, copy the mix block, note.
    private func moreMenu(_ m: MixCard, compact: Bool = false) -> some View {
        Menu {
            if compact {
                let fav = ratings.isFavMix(m.name, v3: isV3)
                Button { detail = m } label: { Label("Mix details", systemImage: "info.circle") }
                Button { Clip.copy(m.block); note = "Copied mix text of #\(m.rank)" } label: { Label("Copy mix text", systemImage: "doc.on.doc") }
                Button { toggleFav(m) } label: { Label(fav ? "Remove favorite" : "Favorite", systemImage: fav ? "heart.slash" : "heart") }
            }
            Button { styleFor = m } label: { Label("Add style label...", systemImage: "paintbrush") }
            Button { addReplace(m, account: "default") } label: { Label("Add to selective replace v4.5", systemImage: "arrow.2.squarepath") }
            Button { addReplace(m, account: "v5") } label: { Label("Add to selective replace v5", systemImage: "arrow.2.squarepath") }
            Button { Clip.copy(m.block); note = "Copied mix block of #\(m.rank)" } label: { Label("Copy mix block", systemImage: "doc.on.doc") }
            Button { editing = m } label: { Label("Edit note...", systemImage: "square.and.pencil") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28).background(Color.black.opacity(0.6), in: Circle())
        }
        .accessibilityIdentifier("mixmore-" + m.id)
    }

    private func addReplace(_ m: MixCard, account: String) {
        Task { @MainActor in
            do {
                try await API.postJSON("/chargen", ["cmd": "mixfallback", "account": account,
                                                    "args": ["action": "add", "text": m.block, "name": m.name]])
                note = "Added #\(m.rank) to selective replace " + (account == "v5" ? "v5" : "v4.5")
            } catch {
                note = "Selective replace failed: " + error.localizedDescription
            }
        }
    }

    private func toggleFav(_ m: MixCard) {
        let v3 = isV3
        let now = !ratings.isFavMix(m.name, v3: v3)
        ratings.setFavMix(m.name, v3: v3, on: now)
        Task { @MainActor in
            do { try await API.postJSON("/fav", ["kind": v3 ? "mixes_v3" : "mixes", "key": m.name, "on": now]) }
            catch { ratings.setFavMix(m.name, v3: v3, on: !now); note = "Fav failed: " + error.localizedDescription }
        }
    }
}

/// One mix's images as a grid. Swipe left or right (or use the arrows) for the next or previous mix,
/// in the same order as the cards you came from.
struct MixPager: View {
    let mixes: [MixCard]
    let isV3: Bool
    var isV5 = false
    @State private var index: Int

    var col: String? = nil

    init(mixes: [MixCard], start: Int, isV3: Bool, isV5: Bool = false, col: String? = nil) {
        self.col = col
        self.mixes = mixes
        self.isV3 = isV3
        self.isV5 = isV5
        _index = State(initialValue: min(max(0, start), max(0, mixes.count - 1)))
    }

    /// v4.5 cards: every image of the mix. V3 and V5 ids are not in that index (it answered 0
    /// images, the empty V5 cards), so those show the card's sample images, the same set the web
    /// gallery opens.
    private func source(_ m: MixCard) -> Source {
        let imgs = MixCardsStore.shared.ordered(m)       // bad / average folders last (#86)
        if isV5 { return Source(kind: .paths, name: "#\(m.rank) samples", v3: true, v5: true, paths: imgs) }
        return m.id.isEmpty || isV3 ? Source(kind: .paths, name: "#\(m.rank) samples", v3: isV3, paths: imgs)
                                    : MixCardsStore.everyImage(m.id, col: col)
    }

    private func step(_ by: Int) {
        let next = index + by
        if next >= 0 && next < mixes.count { index = next }
    }

    var body: some View {
        Group {
            if mixes.isEmpty {
                Text("No mixes").foregroundColor(.secondary)
            } else {
                PushedSource(source: source(mixes[index]))
                    .id("\(index)-" + mixes[index].id)
            }
        }
        .safeAreaInset(edge: .bottom) { if !mixes.isEmpty { bar } }
        .simultaneousGesture(
            DragGesture(minimumDistance: 40).onEnded { v in
                let dx = v.translation.width, dy = v.translation.height
                // a clearly sideways swipe only, so scrolling the grid never changes the mix
                guard abs(dx) > 90, abs(dx) > abs(dy) * 2.5 else { return }
                step(dx < 0 ? 1 : -1)
            }
        )
    }

    private var bar: some View {
        let m = mixes[index]
        return HStack(spacing: 12) {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 40, height: 36) }
                .disabled(index == 0)
                .accessibilityIdentifier("mixpager-prev")
            VStack(spacing: 2) {
                Text("#\(m.rank) " + m.name).font(.footnote.weight(.semibold)).lineLimit(1)
                    .accessibilityIdentifier("mixpager-title")
                Text("\(index + 1) of \(mixes.count) · swipe sideways for the next mix")
                    .font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 40, height: 36) }
                .disabled(index >= mixes.count - 1)
                .accessibilityIdentifier("mixpager-next")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }
}

/// Mix note editor (POST /mix_tags {key, note}).
struct MixNoteSheet: View {
    let key: String
    let onSaved: () -> Void
    @State private var text: String
    @State private var err = ""
    @Environment(\.dismiss) private var dismiss

    init(key: String, start: String, onSaved: @escaping () -> Void) {
        self.key = key
        self.onSaved = onSaved
        _text = State(initialValue: start)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Note, e.g. milf oily mix", text: $text, axis: .vertical).lineLimit(3...6)
                if !err.isEmpty { Text(err).foregroundColor(.red).font(.footnote) }
            }
            .navigationTitle("Mix note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { @MainActor in
                            do {
                                try await API.postJSON("/mix_tags", ["key": key, "note": text])
                                onSaved(); dismiss()
                            } catch { err = error.localizedDescription }
                        }
                    }
                }
            }
        }
    }
}

/// Style label for a mix (POST /mix_tags {key, add/remove}); the PC also writes the style txt lists.
struct MixStyleSheet: View {
    let key: String
    let have: [String]
    let onSaved: () -> Void
    @ObservedObject private var catalog = LabelCatalog.shared
    @ObservedObject private var groups = LabelGroups.shared
    @State private var err = ""
    @Environment(\.dismiss) private var dismiss

    /// #86: the Style group of label_groups.txt in file order (the old "contains style" guess
    /// listed pose labels like "standing sex doggystyle" and "Vibe transfer")
    private var styles: [String] {
        let g = groups.fileGroups["Style"] ?? []
        return g.isEmpty ? catalog.names.filter { ViewerVC.isStyleLabel($0) } : g
    }

    var body: some View {
        NavigationStack {
            List {
                if !err.isEmpty { Text(err).foregroundColor(.red).font(.footnote) }
                ForEach(styles, id: \.self) { s in
                    let on = have.contains(s)
                    Button {
                        Task { @MainActor in
                            do {
                                try await API.postJSON("/mix_tags", ["key": key, on ? "remove" : "add": [s]])
                                onSaved(); dismiss()
                            } catch { err = error.localizedDescription }
                        }
                    } label: {
                        HStack { Text(s); Spacer(); if on { Image(systemName: "checkmark") } }
                    }
                }
            }
            .navigationTitle("Style label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task { await catalog.load(v3: false); await groups.loadFile() }
    }
}

struct MixDetailSheet: View {
    let mix: MixCard
    let isV3: Bool
    var isV5 = false
    var col: String? = nil
    var note: MixNote? = nil
    let onOpen: (Source) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("#\(mix.rank)  " + mix.name).font(.subheadline)
                    Text("\(mix.count.formatted()) images, \(mix.images.count) samples · id \(mix.id)")
                        .font(.caption).foregroundColor(.secondary)
                }
                // your mix note and style tags (#74 item 12)
                if let n = note, !(n.note.isEmpty && n.tags.isEmpty) {
                    Section("Note") {
                        if !n.note.isEmpty { Text(n.note).font(.footnote).textSelection(.enabled) }
                        if !n.tags.isEmpty { Text(n.tags.joined(separator: ", ")).font(.caption).foregroundColor(.secondary) }
                    }
                }
                Section("Mix text") {
                    Text(mix.block).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                        .onTapGesture { Clip.copy(mix.block) }
                    Button("Copy mix text") { Clip.copy(mix.block) }
                        .accessibilityIdentifier("mix-copy")
                    Button("Copy mix id") { Clip.copy(mix.id) }
                }
                Section("Images") {
                    Button { onOpen(Source(kind: .paths, name: "#\(mix.rank) samples", v3: isV3 || isV5,
                                           v5: isV5 ? true : nil, paths: MixCardsStore.shared.ordered(mix))) } label: {
                        Label("Sample images (\(mix.images.count))", systemImage: "photo.on.rectangle")
                    }
                    .accessibilityIdentifier("mix-samples")
                    if !mix.id.isEmpty && !isV3 && !isV5 {      // v4.5 mix ids only
                        Button { onOpen(MixCardsStore.everyImage(mix.id, col: col)) } label: {
                            Label("Every image with this mix", systemImage: "square.grid.3x3")
                        }
                    }
                }
            }
            .navigationTitle("Mix")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

/// How far ahead the mix card covers were already asked for (a class, so updating it never redraws).
final class PrefetchMark {
    var sig = ""
    var upTo = -1
}
