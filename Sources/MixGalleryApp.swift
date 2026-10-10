import SwiftUI

// MARK: - What the grid is showing

enum Selection: Hashable {
    case album(String)
    case label(String, pose: String?)
    case mix(String)
    case query(String)

    var title: String {
        switch self {
        case .album(let n): return n
        case .label(let l, let pose): return pose == nil ? "# " + l : "# " + l + " in " + pose!
        case .mix(let id): return "mix " + id
        case .query(let q): return q
        }
    }

    var albumName: String? {
        switch self {
        case .album(let n): return n
        case .label(_, let pose): return pose
        default: return nil
        }
    }
}

private func oneShot(_ q: String, _ page: Int) async throws -> ([Row], Int) {
    if page > 0 { return ([], 0) }
    let r = try await API.get(RowsResponse.self, "/idsearch", ["q": q])
    return (r.rows, r.rows.count)
}

func fetchPage(_ s: Selection, _ page: Int) async throws -> ([Row], Int) {
    switch s {
    case .album(let n):
        let r = try await API.get(RowsResponse.self, "/pose", ["name": n, "page": String(page), "per": "200"])
        return (r.rows, r.total ?? r.rows.count)
    case .label(let l, let pose):
        var q = ["label": l, "page": String(page), "per": "200"]
        if let p = pose { q["pose"] = p }
        let r = try await API.get(RowsResponse.self, "/labelfilter", q)
        return (r.rows, r.total ?? r.rows.count)
    case .mix(let id):
        return try await oneShot("mix:" + id, page)
    case .query(let q):
        return try await oneShot(q, page)
    }
}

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
    var id: Int { index }
}

struct GridScreen: View {
    let selection: Selection
    @StateObject private var model: GridModel
    @State private var opened: Opened?

    init(selection: Selection) {
        self.selection = selection
        _model = StateObject(wrappedValue: GridModel(fetch: { page in try await fetchPage(selection, page) }))
    }

    var body: some View {
        ZStack {
            GridRepresentable(rows: model.rows,
                              onOpen: { i in opened = Opened(index: i) },
                              onNearEnd: { model.loadMore() })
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
            if model.total > 0 {
                Text("\(model.rows.count.formatted()) / \(model.total.formatted())")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 8)
                    .allowsHitTesting(false)
            }
        }
        .task { await model.loadFirst() }
        .fullScreenCover(item: $opened) { o in
            ViewerRepresentable(rows: model.rows, start: o.index, onClose: { opened = nil })
                .ignoresSafeArea()
        }
    }
}

// MARK: - Sidebar (tags)

struct SideItem: Identifiable, Hashable {
    let name: String
    let count: Int
    var title: String? = nil
    var group: String? = nil
    var id: String { name }
}

struct SidebarView: View {
    let current: Selection?
    let onPick: (Selection) -> Void
    let onSettings: () -> Void

    @State private var seg = 1
    @State private var albums: [SideItem] = []
    @State private var labels: [SideItem] = []
    @State private var mixes: [SideItem] = []
    @State private var filter = ""
    @State private var err: String?
    @State private var loading = false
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
                segButton(0, "rectangle.stack")
                segButton(1, "tag")
                segButton(2, "paintpalette")
            }
            .padding(8)
            .background(Color.white.opacity(0.08), in: Capsule())
            .padding(.horizontal, 14).padding(.top, 14)

            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Filter", text: $filter)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 14).padding(.top, 10)

            if seg == 2 {
                MixGroupChips(selected: $mixGroup, counts: Dictionary(grouping: mixes, by: { $0.group ?? "v45" }).mapValues { $0.count })
                    .padding(.horizontal, 14).padding(.top, 8)
            }

            if let e = err, items.isEmpty {
                Text(e).font(.footnote).foregroundColor(.secondary).padding()
                Spacer()
            } else {
                List(items) { it in
                    Button { onPick(selection(for: it)) } label: {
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
                            Text(it.count.formatted()).font(.footnote).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(isCurrent(it) ? Color.white.opacity(0.14) : Color.clear)
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }

            HStack {
                Button(action: onSettings) {
                    Image(systemName: "gearshape").font(.system(size: 20))
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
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
    }

    private func segButton(_ i: Int, _ symbol: String) -> some View {
        Button { seg = i } label: {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(seg == i ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func selection(for it: SideItem) -> Selection {
        switch seg {
        case 0: return .album(it.name)
        case 1: return .label(it.name, pose: current?.albumName)
        default: return .mix(it.name)
        }
    }

    private func isCurrent(_ it: SideItem) -> Bool {
        guard let c = current else { return false }
        switch (seg, c) {
        case (0, .album(let n)): return n == it.name
        case (1, .label(let l, _)): return l == it.name
        case (2, .mix(let m)): return m == it.name
        default: return false
        }
    }

    private func load() async {
        loading = true
        err = nil
        defer { loading = false }
        do {
            let poses = try await API.get([Pose].self, "/poses")
            albums = poses.map { SideItem(name: $0.pose, count: $0.count) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch { err = error.localizedDescription }
        do {
            let r = try await API.get(LabelsResponse.self, "/labels", ["counts": "1"])
            // union of the DOpus name list and the names actually carried by images; hide empty tags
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
                    Button("Test connection") { Task { await test() } }
                    if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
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
    @State private var selection: Selection?
    @State private var open = false
    @State private var dragX: CGFloat = 0
    @State private var showSettings = false
    @State private var search = ""
    @AppStorage("server") private var server = API.defaultServer

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width * 0.84, 360)
            let closedX = -(w + 16)
            let base: CGFloat = open ? 0 : closedX
            let x = min(0, max(closedX, base + dragX))

            ZStack(alignment: .leading) {
                NavigationStack {
                    Group {
                        if let s = selection {
                            GridScreen(selection: s).id(s)
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "sidebar.left").font(.system(size: 40)).foregroundColor(.secondary)
                                Text("Swipe from the left edge to pick a tag or album")
                                    .foregroundColor(.secondary).multilineTextAlignment(.center)
                            }.padding()
                        }
                    }
                    .navigationTitle(selection?.title ?? "Mix Gallery")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button { setOpen(true) } label: { Image(systemName: "sidebar.left") }
                        }
                    }
                    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic),
                                prompt: "mix:ID  prompt:ID  name:text")
                    .onSubmit(of: .search) { runSearch() }
                }

                if open || dragX != 0 {
                    Color.black.opacity(0.35 * Double(1 - abs(x - 0) / (w + 16)))
                        .ignoresSafeArea()
                        .onTapGesture { setOpen(false) }
                }

                SidebarView(current: selection,
                            onPick: { s in selection = s; setOpen(false) },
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
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .allowsHitTesting(true)
                }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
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
        selection = .query(t)
    }

    private func handle(_ url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        func q(_ k: String) -> String? { c.queryItems?.first(where: { $0.name == k })?.value }
        switch c.host {
        case "pose": if let n = q("name") { selection = .album(n) }
        case "label": if let n = q("name") { selection = .label(n, pose: q("pose")) }
        case "search": if let s = q("q") { selection = .query(s) }
        default: break
        }
    }
}
