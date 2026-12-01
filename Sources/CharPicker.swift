import SwiftUI
import UIKit

struct CrefChar: Decodable, Identifiable, Hashable {
    let name: String
    let mode: String?
    let count: Int
    var id: String { name }
}

struct CrefsResponse: Decodable {
    let chars: [CrefChar]
}

struct GenCharsResponse: Decodable {
    let all: [String]
}

/// One cref thumbnail loaded through the shared image cache.
struct CrefThumb: View {
    let name: String
    @State private var img: UIImage?

    var body: some View {
        Color.white.opacity(0.08)
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .overlay {
            if let img = img {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.square").foregroundColor(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear { load() }
    }

    private func load() {
        guard img == nil, let u = API.url("/cref_thumb", ["c": name, "i": "0"]) else { return }
        ImageLoader.shared.load(u) { i in img = i }
    }
}

/// Pick a character to regenerate as. Ref characters (with thumbnails) first, then the favorites list.
struct CharPickerSheet: View {
    var title = "Regen as character"
    let onPick: (String) -> Void

    @State private var crefs: [CrefChar] = []
    @State private var favs: [String] = []
    @State private var query = ""
    @State private var typed = ""
    @State private var err: String?
    @Environment(\.dismiss) private var dismiss

    private let cols = [GridItem(.adaptive(minimum: 104), spacing: 10)]

    private var shownCrefs: [CrefChar] {
        query.isEmpty ? crefs : crefs.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var shownFavs: [String] {
        query.isEmpty ? favs : favs.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let e = err { Text(e).font(.footnote).foregroundColor(.secondary) }

                    if !shownCrefs.isEmpty {
                        Text("Character refs").font(.footnote).foregroundColor(.secondary)
                        LazyVGrid(columns: cols, spacing: 10) {
                            ForEach(shownCrefs) { c in
                                Button { pick(c.name) } label: {
                                    VStack(spacing: 4) {
                                        CrefThumb(name: c.name)
                                        Text(c.name).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !shownFavs.isEmpty {
                        Text("Favorites").font(.footnote).foregroundColor(.secondary).padding(.top, 6)
                        ForEach(shownFavs, id: \.self) { n in
                            Button { pick(n) } label: {
                                HStack {
                                    Text(n)
                                    Spacer()
                                }
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }

                    Text("Other name").font(.footnote).foregroundColor(.secondary).padding(.top, 6)
                    HStack {
                        TextField("type a character name", text: $typed)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .padding(10)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        Button("Go") {
                            let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !t.isEmpty { pick(t) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(14)
            }
            .searchable(text: $query, prompt: "Filter characters")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await load() }
    }

    private func pick(_ name: String) {
        onPick(name)
        dismiss()
    }

    private func load() async {
        do {
            crefs = try await API.get(CrefsResponse.self, "/crefs").chars
        } catch {
            err = "Ref list: " + error.localizedDescription
        }
        if let r = try? await API.get(GenCharsResponse.self, "/genchars") {
            favs = r.all.filter { !$0.lowercased().hasPrefix("custom char") }
        }
    }
}

// MARK: - Character lists (#17): every source as a whole list, kept on the phone

struct CharItem: Hashable {
    let name: String
    let series: String
    let count: Int
    /// text the v4.5 / v3 formats use ("" = the name)
    let tag: String
    /// lowercased name / series, for searching
    let key: String
    let skey: String

    init(_ name: String, _ series: String = "", _ count: Int = 0, _ tag: String = "") {
        self.name = name
        self.series = series
        self.count = count
        self.tag = tag
        key = name.lowercased()
        skey = series.lowercased()
    }

    // the char gen settings page's copy formats
    private var styleTag: String { tag.isEmpty ? name : tag }
    var v45: String { "1.6::" + (series.isEmpty ? styleTag : styleTag + ", " + series) + "::" }
    var v3: String { "{{{" + (series.isEmpty ? styleTag : styleTag + "," + series) + "}}}" }
}

/// A character search: plain words match the name or series, `s:` (everything after it) the series only.
struct CharQuery: Equatable {
    var words: [String] = []
    var seriesAny: [String] = []     // plain text spelled as a short series name (jjk)
    var series: [String] = []        // s: the text itself plus what its short name stands for
    var isEmpty: Bool { words.isEmpty && series.isEmpty }

    init(_ text: String, aliases: [(String, String)]) {
        let q = text.lowercased().trimmingCharacters(in: .whitespaces)
        var plain = q
        if let r = q.range(of: #"(^|\s)s:"#, options: .regularExpression) {
            plain = String(q[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let s = String(q[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { series = [s] + aliases.filter { $0.0 == s }.map { $0.1 } }
        }
        if !plain.isEmpty {
            words = plain.split(separator: " ").map(String.init)
            seriesAny = aliases.filter { $0.0 == plain }.map { $0.1 }
        }
    }

    func matches(_ c: CharItem) -> Bool {
        if !series.isEmpty && !series.contains(where: { c.skey.contains($0) }) { return false }
        if words.isEmpty { return true }
        if words.allSatisfy({ c.key.contains($0) }) || words.allSatisfy({ c.skey.contains($0) }) { return true }
        return seriesAny.contains { c.skey.contains($0) }
    }
}

@MainActor
final class CharStore: ObservableObject {
    static let shared = CharStore()
    @Published private(set) var lists: [String: [CharItem]] = [:]
    @Published private(set) var aliases: [(String, String)] = []
    @Published private(set) var recent: [CharItem] = []
    /// favorites added from the hold menu (phone only; the PC's favorites list is not written)
    @Published private(set) var myFavs: [CharItem] = []
    @Published private(set) var failed: [String: String] = [:]
    private var versions: [String: String] = [:]
    private var busy = Set<String>()
    private var checked: [String: Date] = [:]

    private init() {
        recent = Self.read("charRecent")
        myFavs = Self.read("charMyFavs")
    }

    private static func read(_ key: String) -> [CharItem] {
        (UserDefaults.standard.array(forKey: key) as? [[String]] ?? []).compactMap {
            $0.count >= 3 ? CharItem($0[0], $0[1], 0, $0[2]) : nil
        }
    }

    private static func write(_ key: String, _ items: [CharItem]) {
        UserDefaults.standard.set(items.map { [$0.name, $0.series, $0.tag] }, forKey: key)
    }

    func used(_ c: CharItem) {
        recent.removeAll { $0.key == c.key }
        recent.insert(c, at: 0)
        if recent.count > 100 { recent.removeLast(recent.count - 100) }
        Self.write("charRecent", recent)
    }

    func isFav(_ c: CharItem) -> Bool { myFavs.contains { $0.key == c.key } }

    func toggleFav(_ c: CharItem) {
        if isFav(c) { myFavs.removeAll { $0.key == c.key } } else { myFavs.append(c) }
        Self.write("charMyFavs", myFavs)
    }

    /// The list behind one tab.
    func items(_ tab: String) -> [CharItem] {
        switch tab {
        case "recent": return recent
        case "favorites":
            let list = lists[tab] ?? []
            let have = Set(list.map { $0.key })
            return myFavs.filter { !have.contains($0.key) } + list
        default: return lists[tab] ?? []
        }
    }

    private static func file(_ src: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("charlist_" + src + ".json")
    }

    private struct Parsed { let v: String; let same: Bool; let items: [CharItem] }

    nonisolated private static func parse(_ data: Data) -> Parsed? {
        guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let v = d["v"] as? String else { return nil }
        let items = ((d["items"] as? [[Any]]) ?? []).compactMap { r -> CharItem? in
            guard r.count >= 2, let n = r[0] as? String, !n.isEmpty else { return nil }
            return CharItem(n, (r[1] as? String) ?? "", r.count > 2 ? ((r[2] as? NSNumber)?.intValue ?? 0) : 0,
                            r.count > 3 ? ((r[3] as? String) ?? "") : "")
        }
        return Parsed(v: v, same: (d["same"] as? Bool) ?? false, items: items)
    }

    /// The saved list at once, then the server's when it changed (asked again after a minute at most).
    /// Reading and decoding run off the main thread: the big lists have about 40,000 names.
    func load(_ src: String) async {
        guard src != "recent", !busy.contains(src) else { return }
        if let t = checked[src], Date().timeIntervalSince(t) < 60, lists[src] != nil { return }
        busy.insert(src)
        defer { busy.remove(src) }
        let f = Self.file(src)
        if versions[src] == nil,
           let old = await Task.detached(priority: .userInitiated, operation: { (try? Data(contentsOf: f)).flatMap { Self.parse($0) } }).value {
            take(src, old)
        }
        var q = ["src": src]
        if let v = versions[src] { q["v"] = v }
        guard let u = API.url("/charlist", q) else { failed[src] = "Set the server address in Settings"; return }
        do {
            let (data, resp) = try await URLSession.shared.data(from: u)
            if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw APIError.http(h.statusCode, "") }
            guard let got = await Task.detached(priority: .userInitiated, operation: { Self.parse(data) }).value else {
                throw URLError(.cannotParseResponse)
            }
            checked[src] = Date()
            failed[src] = nil
            if !got.same {
                take(src, got)
                Task.detached(priority: .utility) { try? data.write(to: f, options: .atomic) }
            }
        } catch {
            if versions[src] == nil { failed[src] = error.localizedDescription }
        }
    }

    private func take(_ src: String, _ p: Parsed) {
        versions[src] = p.v
        if src == "aliases" { aliases = p.items.map { ($0.key, $0.skey) } } else { lists[src] = p.items }
    }
}

/// Pick one or several characters. One tab per source (order and visibility: Settings > Order > Character
/// picker tabs). Search covers the open tab or every tab; `s:jjk` = by series. Hold a name for its v4.5 / v3 style.
struct MultiCharPicker: View {
    let title: String
    @Binding var picked: [String]
    /// Pick-one mode: tapping a name hands it here and closes the picker.
    var onSingle: ((String) -> Void)? = nil
    /// Pick-one mode, a v4.5 / v3 style from the hold menu (falls back to onSingle)
    var onStyled: ((String) -> Void)? = nil

    @ObservedObject private var store = CharStore.shared
    @AppStorage("charPickerTab") private var tab = "favorites"
    @State private var showPicked = false
    @State private var everyTab = false
    @State private var query = ""
    @State private var shown: [CharItem] = []
    @State private var shownFor = ""          // what `shown` was worked out for (list identity)
    @State private var suggested: [String] = []
    @State private var images: PromptRoute?
    @Environment(\.dismiss) private var dismiss

    private static let letters = Array("#ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
    private var tabs: [String] { let v = OrderList.charTabs.visible; return v.isEmpty ? ["favorites"] : v }
    private var q: String { query.trimmingCharacters(in: .whitespaces) }
    /// tabs sorted by name get the A-Z rail
    private var hasRail: Bool { q.isEmpty && !showPicked && ["database", "waifulist", "clips"].contains(tab) && shown.count > 100 }
    /// Changes whenever `shown` has to be worked out again.
    private var workKey: String {
        let n = (everyTab && !q.isEmpty ? tabs : [tab]).map { String(store.items($0).count) }.joined(separator: ",")
        return [tab, q, everyTab ? "1" : "0", showPicked ? "1" : "0", n, String(store.aliases.count)].joined(separator: "|")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabBar
                list
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search, or s:series (s:jjk)")
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.never)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if onSingle != nil {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button("Clear") { picked = []; showPicked = false }.disabled(picked.isEmpty)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done" + (picked.isEmpty ? "" : " (\(picked.count))")) { dismiss() }
                        .accessibilityIdentifier("charpick-done")
                }
            }
        }
        .onAppear { if !tabs.contains(tab) { tab = tabs[0] } }
        .task { await store.load("aliases") }
        .task(id: tab) { await store.load(tab) }
        .task(id: everyTab && !q.isEmpty) {
            guard everyTab, !q.isEmpty else { return }
            for t in tabs { await store.load(t) }
        }
        .task(id: workKey) { await work() }
        .task(id: q + "|" + tab + (everyTab ? "1" : "0")) { await suggest() }
        .fullScreenCover(item: $images) { r in PromptIdScreen(start: r.source) { images = nil } }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if !picked.isEmpty {
                    chip("Picked \(picked.count)", on: showPicked, "picked") { showPicked = true }
                }
                ForEach(tabs, id: \.self) { t in
                    chip(OrderList.charTabs.name(t), on: !showPicked && !(everyTab && !q.isEmpty) && tab == t, t) {
                        tab = t
                        showPicked = false
                        everyTab = false
                    }
                }
                if !q.isEmpty {
                    chip("Every tab", on: everyTab && !showPicked, "every") { everyTab.toggle(); showPicked = false }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
    }

    private func chip(_ text: String, on: Bool, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(on ? Color.white.opacity(0.9) : Color.white.opacity(0.1), in: Capsule())
                .foregroundColor(on ? .black : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("charpick-tab-" + id)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            List {
                if !q.isEmpty && !showPicked && !q.lowercased().contains("s:") {
                    row(CharItem(q), "typed", note: "Use the typed name")
                }
                ForEach(suggested, id: \.self) { n in row(CharItem(n), "danbooru", note: "char gen match") }
                // by position, not by name: SwiftUI never compares 40,000 names on a redraw
                ForEach(0..<shown.count, id: \.self) { i in
                    if i < shown.count { row(shown[i], listId) }
                }
                if shown.isEmpty { emptyRow }
            }
            .listStyle(.plain)
            .id(shownFor)
            .overlay(alignment: .trailing) { if hasRail { rail(proxy) } }
        }
    }

    private var listId: String {
        if showPicked { return "picked" }
        return tab == "favorites" ? "fav" : (tab == "refs" ? "ref" : tab)
    }

    @ViewBuilder private var emptyRow: some View {
        if let e = store.failed[tab], !showPicked {
            VStack(alignment: .leading, spacing: 6) {
                Text("Could not load this list: " + e).font(.footnote).foregroundColor(.secondary)
                Button("Try again") { Task { await store.load(tab) } }
            }
        } else if store.lists[tab] == nil && tab != "recent" && !showPicked {
            ProgressView()
        } else {
            Text(q.isEmpty ? "Nothing here yet" : "No match").foregroundColor(.secondary)
        }
    }

    private func rail(_ proxy: ScrollViewProxy) -> some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                ForEach(Self.letters, id: \.self) { l in
                    Text(l).font(.system(size: 10, weight: .semibold)).foregroundColor(.accentColor)
                        .frame(width: 22, height: geo.size.height / CGFloat(Self.letters.count))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let k = Int(v.location.y / max(1, geo.size.height) * CGFloat(Self.letters.count))
                jump(Self.letters[min(max(0, k), Self.letters.count - 1)], proxy)
            })
        }
        .frame(width: 22)
        .padding(.vertical, 6)
    }

    private func jump(_ letter: String, _ proxy: ScrollViewProxy) {
        if letter == "#" { if !shown.isEmpty { proxy.scrollTo(0, anchor: .top) }; return }
        let low = letter.lowercased()
        // the lists are sorted: first name at or after the letter
        var a = 0, b = shown.count
        while a < b { let m = (a + b) / 2; if shown[m].key < low { a = m + 1 } else { b = m } }
        if a < shown.count { proxy.scrollTo(a, anchor: .top) }
    }

    private func pick(_ c: CharItem, _ text: String, styled: Bool) {
        store.used(c)
        if let one = onSingle {
            if styled, let s = onStyled { s(text) } else { one(text) }
            dismiss()
            return
        }
        if let i = picked.firstIndex(of: text) { picked.remove(at: i) } else { picked.append(text) }
        if picked.isEmpty { showPicked = false }
    }

    private func row(_ c: CharItem, _ list: String, note: String = "") -> some View {
        // a name counts as picked in any of its styles; a tap then takes that one off
        let mine = picked.first { $0 == c.name || $0 == c.v45 || $0 == c.v3 }
        return Button { pick(c, mine ?? c.name, styled: false) } label: {
            HStack(spacing: 10) {
                Image(systemName: mine != nil ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21))
                    .foregroundColor(mine != nil ? .green : .secondary)
                if list == "ref" {
                    // framed and clipped: a wide ref used to cover the check mark and the name
                    CrefThumb(name: c.name).frame(width: 40, height: 60).clipped()
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.name).lineLimit(2)
                    let sub = note.isEmpty ? (mine != nil && mine != c.name ? (mine ?? "") : c.series) : note
                    if !sub.isEmpty { Text(sub).font(.caption).foregroundColor(.secondary).lineLimit(1) }
                }
                Spacer()
                if c.count > 0 {
                    Text(list == "ref" ? "\(c.count) ref" + (c.count == 1 ? "" : "s") : c.count.formatted())
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("charpick-" + list + "-" + c.name)
        .contextMenu { menu(c) }
    }

    @ViewBuilder private func menu(_ c: CharItem) -> some View {
        Section {
            Button { use(c, c.v45) } label: { Text("Use v4.5 / V5: " + c.v45) }
            Button { use(c, c.v3) } label: { Text("Use v3: " + c.v3) }
            Button { use(c, c.name) } label: { Text("Use plain name") }
        }
        Section {
            Button { Clip.copy(c.v45) } label: { Label("Copy as v4.5 / V5", systemImage: "doc.on.doc") }
            Button { Clip.copy(c.v3) } label: { Label("Copy as v3", systemImage: "doc.on.doc") }
            Button { Clip.copy(c.name) } label: { Label("Copy name", systemImage: "doc.on.doc") }
        }
        Section {
            Button { store.toggleFav(c) } label: {
                Label(store.isFav(c) ? "Remove from favorites" : "Favorite", systemImage: store.isFav(c) ? "heart.slash" : "heart")
            }
            Button {
                var f = FilterState()
                f.chars = [c.name]
                images = PromptRoute(source: Source(kind: .global, name: "", filter: f))
            } label: { Label("Show images", systemImage: "photo.on.rectangle") }
        }
    }

    /// Hold menu: this style in place of whatever style of the name was picked.
    private func use(_ c: CharItem, _ text: String) {
        if onSingle == nil { picked.removeAll { $0 != text && ($0 == c.name || $0 == c.v45 || $0 == c.v3) } }
        if onSingle == nil && picked.contains(text) { return }
        pick(c, text, styled: text != c.name)
    }

    /// Filters off the main thread; a newer search cancels this one.
    private func work() async {
        let key = workKey
        if showPicked {
            let all = tabs.flatMap { store.items($0) } + store.recent
            let names = picked
            shown = names.map { n in all.first { $0.name == n || $0.v45 == n || $0.v3 == n } ?? CharItem(n) }
            shownFor = key
            return
        }
        let query = CharQuery(q, aliases: store.aliases)
        if query.isEmpty {
            shown = store.items(tab)
            shownFor = tab
            return
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        if Task.isCancelled { return }
        let sources = (everyTab ? tabs : [tab]).map { store.items($0) }
        let got = await Task.detached(priority: .userInitiated) { () -> [CharItem] in
            var out: [CharItem] = [], seen = Set<String>()
            for l in sources {
                for c in l where query.matches(c) && seen.insert(c.key).inserted { out.append(c) }
            }
            // names that start with the text first, the rest in list order
            guard let w = query.words.first else { return out }
            return out.filter { $0.key.hasPrefix(w) } + out.filter { !$0.key.hasPrefix(w) }
        }.value
        if Task.isCancelled { return }
        shown = got
        shownFor = key
    }

    /// Danbooru tab / Every tab: the char gen's own matches for the typed name (also males and others the
    /// lists leave out).
    private func suggest() async {
        let t = q
        guard t.count >= 2, !t.lowercased().contains("s:"), tab == "danbooru" || everyTab else { suggested = []; return }
        try? await Task.sleep(nanoseconds: 300_000_000)
        if Task.isCancelled { return }
        guard let d = try? await Chargen.send("charsuggest", ["q": t, "limit": 12]) else { suggested = []; return }
        let names = ((d["matches"] as? [Any]) ?? []).compactMap { v -> String? in
            if let s = v as? String { return s }
            if let dd = v as? [String: Any] { return (dd["name"] as? String) ?? (dd["char"] as? String) }
            if let a = v as? [Any], let s = a.first as? String { return s }
            return nil
        }
        let known = Set((store.lists["danbooru"] ?? []).map { $0.key })
        var seen = Set<String>()
        if !Task.isCancelled { suggested = names.filter { !known.contains($0.lowercased()) && seen.insert($0).inserted } }
    }
}
