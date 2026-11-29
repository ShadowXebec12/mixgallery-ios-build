import SwiftUI

// MARK: - App entry and the bottom tab bar (Albums, Search, Jobs, Wiki)

@main
struct MixGalleryApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        Prefs.applyTestHooks()
        // An earlier build stored an empty address; an empty value must fall back to the real one.
        let d = UserDefaults.standard
        if (d.string(forKey: "server") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            d.set(API.defaultServer, forKey: "server")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView().preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @ObservedObject private var router = Router.shared
    /// tabs built so far: a tab is made on its first visit and then kept (like TabView)
    @State private var visited: Set<Int> = []
    @State private var keyboard = false

    /// #90: six tabs. The system tab bar shows five on a phone and puts the rest under "More", so the
    /// bar is our own, with smaller items. Tags 0-4 are unchanged (Router, Shortcuts); Mixes = 5.
    struct TabItem: Identifiable {
        let tag: Int
        let title: String
        let icon: String
        var id: Int { tag }
    }
    static let tabs: [TabItem] = [
        TabItem(tag: 0, title: "Albums", icon: "square.grid.2x2"), TabItem(tag: 1, title: "Search", icon: "magnifyingglass"),
        TabItem(tag: 5, title: "Mixes", icon: "paintpalette"), TabItem(tag: 2, title: "Jobs", icon: "list.bullet.rectangle"),
        TabItem(tag: 3, title: "Wiki", icon: "book"), TabItem(tag: 4, title: "Unlabeled", icon: "tag.slash"),
    ]
    static let barHeight: CGFloat = 46

    var body: some View {
        // The tabs end where the bar starts (like the system TabView did): the bar is laid out under
        // them, not drawn over them, so no grid / selection bar / pill can sit under it. (#90 drew it
        // as an overlay with a safe-area spacer, which the UIKit grid ignored: the pill went under the bar.)
        VStack(spacing: 0) {
            ZStack {
                ForEach(Self.tabs) { t in
                    if visited.contains(t.tag) || router.tab == t.tag {
                        let on = router.tab == t.tag
                        tabView(t.tag)
                            .environment(\.tabTag, t.tag)
                            .opacity(on ? 1 : 0)
                            .allowsHitTesting(on)
                            .accessibilityHidden(!on)
                            .zIndex(on ? 1 : 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !keyboard { tabBar }
        }
        .onAppear { visited.insert(router.tab) }
        .onChange(of: router.tab) { t in
            visited.insert(t)
            // hidden tabs stay mounted, so a grid's onAppear no longer runs on a tab switch: put back
            // the version flag of the grid last shown in the tab you switch to
            if let v = TabGridVersion.byTab[t] { API.v5 = v }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        .onOpenURL { router.handle($0) }
        .task {
            await RatingsStore.shared.refresh()
            _ = LabelRetry.shared          // starts the background retry of failed label changes
            if !ProcessInfo.processInfo.arguments.contains("-uiTestNoSync") {
                LabelSync.shared.start()
                await LaptopSync.shared.start()
            }
        }
    }
}

extension RootView {
    @ViewBuilder
    func tabView(_ tag: Int) -> some View {
        switch tag {
        case 0: AlbumsTab()
        case 1: SearchTab()
        case 2: JobsTab()
        case 3: WikiTab()
        case 4: UnlabeledTab()
        default: MixesTab()
        }
    }

    /// the bottom bar: six small items (icon + caption), the picked one in the accent color
    var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(Self.tabs) { t in
                let on = router.tab == t.tag
                Button { router.tab = t.tag } label: {
                    VStack(spacing: 2) {
                        Image(systemName: t.icon).font(.system(size: 18, weight: on ? .semibold : .regular))
                        Text(t.title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: Self.barHeight)
                    .foregroundColor(on ? .accentColor : Color(white: 0.6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("tab-" + t.title)
            }
        }
        .padding(.horizontal, 2)
        .background(.bar, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabbar")
    }
}

/// Which bottom tab a view lives in (-1 = not in a tab, e.g. a sheet)
private struct TabTagKey: EnvironmentKey {
    static let defaultValue = -1
}

extension EnvironmentValues {
    var tabTag: Int {
        get { self[TabTagKey.self] }
        set { self[TabTagKey.self] = newValue }
    }
}

/// The V5 flag of the grid last shown in each tab (API.v5 follows the grid on screen)
enum TabGridVersion {
    static var byTab: [Int: Bool] = [:]
}

/// #90: the mix cards on their own tab (still also in the Albums sidebar)
struct MixesTab: View {
    @State private var path: [Source] = []

    var body: some View {
        NavigationStack(path: $path) {
            MixCardsScreen(onOpen: { s in path.append(s) })
                .navigationDestination(for: Source.self) { s in PushedSource(source: s) }
        }
    }
}

// MARK: - Albums tab: the grid with the swipe-in sidebar

enum AlbumsRoute: Hashable {
    case mixCards
    case source(Source)
}

/// A pushed grid that owns its own source (mix samples, a mix's images, ...).
struct PushedSource: View {
    @State var source: Source
    /// #106: views opened from this pushed grid's back menu (tap back = previous one, then the screen before)
    @State private var trail: [Source] = []
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var history = AlbumHistory.shared

    var body: some View {
        SourceView(source: $source)
            // #106: hold the back arrow = the views you came through + recent albums / searches, jump to one
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        if !trail.isEmpty {
                            Section("Back in this screen") {
                                ForEach(Array(trail.enumerated().reversed()), id: \.offset) { i, s in
                                    Button(s.title) { source = s; trail.removeSubrange(i...) }
                                }
                            }
                        }
                        Section("Recent views") {
                            ForEach(Array(history.items.filter { $0.source.identityIgnoringSort != source.identityIgnoringSort }.prefix(12))) { e in
                                Button { trail.append(source); source = e.source } label: {
                                    Label(e.source.title, systemImage: AlbumHistory.icon(e.source))
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                    } primaryAction: {
                        if let t = trail.popLast() { source = t } else { dismiss() }
                    }
                    .accessibilityIdentifier("pushed-back")
                }
            }
            .background(SwipeBackEnabler().frame(width: 0, height: 0))
            .onAppear { history.add(source) }
            .onChange(of: source) { s in history.add(s) }
    }
}

/// #106: hiding the system back button also turns off the edge swipe back; this puts it back on
/// for the screen it sits in (the holder is the pop gesture's delegate while the screen is shown).
struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Holder { Holder() }
    func updateUIViewController(_ vc: Holder, context: Context) {}

    final class Holder: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

struct AlbumsTab: View {
    // Restored on launch, so a crash or a force quit comes back to the album that was open.
    @State private var source: Source? = SessionState.loadSource()
    @State private var path: [AlbumsRoute] = []
    @State private var open = false
    @State private var dragX: CGFloat = 0
    @State private var showSettings = false
    @State private var showBookmarks = false
    @State private var posePrev: Source?
    /// Back button: every view you left (sort-only changes are not steps), newest last
    @State private var backStack: [Source] = []
    @State private var lastSource: Source?
    @State private var goingBack = false
    @State private var showHistory = false
    @ObservedObject private var history = AlbumHistory.shared
    @ObservedObject private var router = Router.shared

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width * 0.84, 360)
            let closedX = -(w + 16)
            let base: CGFloat = open ? 0 : closedX
            let x = min(0, max(closedX, base + dragX))

            ZStack(alignment: .leading) {
                NavigationStack(path: $path) {
                    Group {
                        if source != nil {
                            SourceView(source: Binding(get: { source ?? Source(kind: .global, name: "") },
                                                       set: { source = $0 }),
                                       onOpenMixCards: { path.append(.mixCards) })
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "sidebar.left").font(.system(size: 40)).foregroundColor(.secondary)
                                Text("Swipe from the left edge to pick a tag or album")
                                    .foregroundColor(.secondary).multilineTextAlignment(.center)
                                Button("Mix card view") { path.append(.mixCards) }
                                    .buttonStyle(.bordered)
                            }
                            .padding()
                            .navigationTitle("Mix Gallery")
                            .navigationBarTitleDisplayMode(.inline)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            // tap = one step back; hold = the trail, jump back several steps
                            if !backStack.isEmpty {
                                Menu {
                                    ForEach(Array(backStack.enumerated().reversed().prefix(12)), id: \.offset) { i, s in
                                        Button(s.title) { goBack(to: i) }
                                    }
                                    // #106: also the recent albums / searches, like the pushed screens' back menu
                                    Section("Recent views") {
                                        ForEach(Array(history.items.filter { $0.source.identityIgnoringSort != source?.identityIgnoringSort }.prefix(10))) { e in
                                            Button { goHistory(e.source) } label: { Label(e.source.title, systemImage: AlbumHistory.icon(e.source)) }
                                        }
                                    }
                                } label: {
                                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                                } primaryAction: { goBack(to: backStack.count - 1) }
                                .accessibilityIdentifier("toolbar-back")
                            }
                        }
                        ToolbarItem(placement: .navigationBarLeading) {
                            // tap = sidebar; hold = recent views + More history (HashPhotos)
                            Menu {
                                ForEach(Array(history.items.prefix(10))) { e in
                                    Button { goHistory(e.source) } label: { Label(e.source.title, systemImage: AlbumHistory.icon(e.source)) }
                                }
                                Button { showHistory = true } label: { Label("More history...", systemImage: "clock.arrow.circlepath") }
                            } label: { Image(systemName: "sidebar.left") } primaryAction: { setOpen(true) }
                                .accessibilityIdentifier("toolbar-sidebar")
                        }
                    }
                    // tap the title: HashPhotos style history (recent views, full history, settings)
                    .toolbarTitleMenu {
                        Button { pick(Source(kind: .global, name: "")) } label: { Label("All albums", systemImage: "globe") }
                        Menu {
                            ForEach(Array(history.items.prefix(10))) { e in
                                Button { goHistory(e.source) } label: { Label(e.source.title, systemImage: AlbumHistory.icon(e.source)) }
                            }
                        } label: { Label("Recent views", systemImage: "clock") }
                        Button { showHistory = true } label: { Label("More history...", systemImage: "clock.arrow.circlepath") }
                        Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                    }
                    .navigationDestination(for: AlbumsRoute.self) { r in
                        switch r {
                        case .mixCards: MixCardsScreen(onOpen: { s in path.append(.source(s)) })
                        case .source(let s): PushedSource(source: s)
                        }
                    }
                }

                if open || dragX != 0 {
                    Color.black.opacity(0.35 * Double(1 - abs(x) / (w + 16)))
                        .ignoresSafeArea()
                        .onTapGesture { setOpen(false) }
                }

                SidebarView(current: source,
                            onPick: { s in pick(s) },
                            onExclude: { tag, v3 in exclude(tag, v3: v3) },
                            onSettings: { showSettings = true },
                            onBookmarks: { showBookmarks = true },
                            onMixCards: { path = [.mixCards]; setOpen(false) },
                            onFilter: { s in
                                path = []
                                source = s
                                if PinnedFilters.isOn { PinnedFilters.save(s.filter) }
                            })
                    .frame(width: w)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .padding(.vertical, 10)
                    .offset(x: x)
                    .simultaneousGesture(dragGesture(closedX: closedX, base: base))

                if !open && path.isEmpty {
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
        .sheet(isPresented: $showBookmarks) {
            BookmarksSheet { s in pick(s) }
        }
        .onChange(of: router.albumsSource) { s in
            if let s = s {
                path = []
                source = s
                router.albumsSource = nil
            }
        }
        .onAppear {
            if let s = router.albumsSource {
                source = s
                router.albumsSource = nil
            }
        }
        // Remember the open album for the next launch.
        .onChange(of: source) { s in
            SessionState.saveSource(s)
            if goingBack {
                goingBack = false
            } else if let old = lastSource, old.identityIgnoringSort != s?.identityIgnoringSort {
                backStack.append(old)
                if backStack.count > 30 { backStack.removeFirst(backStack.count - 30) }
            }
            lastSource = s
            if let s = s { history.add(s) }
        }
        .sheet(isPresented: $showHistory) { HistorySheet { s in goHistory(s) } }
        .onAppear { if lastSource == nil { lastSource = source } }
        // pose labels drawer (sidebar Tags tab): every pick shows at once, no labels left = back
        .onAppear { PosePick.shared.onApply = { s in posePicked(s) } }
        .onReceive(NotificationCenter.default.publisher(for: .openPosesSidebar)) { _ in setOpen(true) }
    }

    private func pick(_ s: Source) {
        var next = s
        // "Keep filters when switching albums": carry the pinned filter set onto the new view
        if next.supportsFilters, !next.filter.isActive, let pinned = PinnedFilters.load() { next.filter = pinned }
        // the sort you last used in this album
        if next.filter.sort.isEmpty, let so = SessionState.sort(for: next), !so.isEmpty { next.filter.sort = so }
        path = []
        source = next
        setOpen(false)
    }

    /// The X next to a tag: exclude it from the current view (or from all albums when nothing is open).
    private func exclude(_ tag: String, v3: Bool) {
        if var s = source, s.supportsFilters, s.v3 == v3 {
            if let i = s.filter.exclude.firstIndex(of: tag) { s.filter.exclude.remove(at: i) }
            else {
                s.filter.include.removeAll { $0 == tag }
                s.filter.exclude.append(tag)
            }
            source = s
        } else {
            var f = FilterState()
            f.exclude = [tag]
            path = []
            source = Source(kind: .global, name: "", v3: v3, filter: f)
        }
        if PinnedFilters.isOn, let s = source { PinnedFilters.save(s.filter) }
    }

    private func posePicked(_ s: Source?) {
        path = []
        if let s = s {
            if source?.kind != .posetag { posePrev = source }
            source = s
        } else {
            if let p = posePrev { source = p }      // its grid restores its own scroll spot
            posePrev = nil
        }
    }

    /// Reopen a history view as it was (filters and sort kept; its grid restores its scroll spot).
    private func goHistory(_ s: Source) {
        path = []
        source = s
        setOpen(false)
    }

    /// Back to backStack[i] (its grid restores its own scroll spot); later steps are dropped.
    private func goBack(to i: Int) {
        guard i >= 0, i < backStack.count else { return }
        let target = backStack[i]
        backStack.removeSubrange(i...)
        goingBack = target.identityIgnoringSort != source?.identityIgnoringSort
        path = []
        source = target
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
                // a mostly vertical swipe (scrolling, swipe up for filters) never moves the sidebar
                if abs(v.translation.width) <= abs(v.translation.height) { setOpen(open); return }
                let proj = min(0, max(closedX, base + v.predictedEndTranslation.width))
                setOpen(proj > closedX / 2)
            }
    }
}

// MARK: - Bookmarks (saved views)

struct BookmarksSheet: View {
    let onPick: (Source) -> Void
    @ObservedObject private var store = BookmarkStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: Source?
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                if store.items.isEmpty {
                    Text("No bookmarks yet. Use the view options button (top right of a grid) and pick \"Bookmark this view\".")
                        .foregroundColor(.secondary)
                }
                ForEach(store.items, id: \.self) { s in
                    Button { onPick(s); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(store.name(s)).lineLimit(2)
                            if s.kind != .global, !s.filter.summary.isEmpty {
                                Text(s.filter.summary).font(.caption).foregroundColor(.secondary).lineLimit(2)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("bookmark-" + s.title)
                    .contextMenu {
                        Button { newName = store.name(s); renaming = s } label: { Label("Rename", systemImage: "pencil") }
                    }
                }
                .onDelete { store.remove(at: $0) }
            }
            .alert("Name this bookmark", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") { if let s = renaming { store.rename(s, to: newName) }; renaming = nil }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { EditButton() }
            }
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
    let onExclude: (String, Bool) -> Void
    let onSettings: () -> Void
    let onBookmarks: () -> Void
    let onMixCards: () -> Void
    /// Tags tab "All filters" mode: change the open view's filters (sidebar stays open)
    var onFilter: (Source) -> Void = { _ in }

    @State private var seg = 0
    @AppStorage("drawerAllFilters") private var drawerAll = false
    @State private var v3 = false
    @State private var ver = 0      // 0 = 4.5, 1 = V5, 2 = V3, 3 = V4, 4 = v4.5 curated
    /// col= of the v4 / v4.5 curated albums (nil = v4.5, V5, V3)
    private var col: String? { ver == 3 ? "v4" : (ver == 4 ? "v45c" : nil) }
    @State private var albums: [SideItem] = []
    @State private var labels: [SideItem] = []
    @State private var mixes: [SideItem] = []
    @State private var styleNames: Set<String> = []
    @State private var filter = ""
    @State private var err: String?
    @State private var mixGroup = "chunk"
    @ObservedObject private var catalog = LabelCatalog.shared
    // Tags tab = the web gallery's pose labels drawer (#70)
    @ObservedObject private var pick = PosePick.shared
    @ObservedObject private var hideStore = ExcludePresetStore.shared
    @State private var poseTags: [PoseBase] = []
    @State private var poseErr = ""

    private func matches(_ it: SideItem) -> Bool {
        filter.isEmpty || it.name.localizedCaseInsensitiveContains(filter)
            || (it.title ?? "").localizedCaseInsensitiveContains(filter)
    }

    private var plainItems: [SideItem] {
        var base = seg == 0 ? albums : mixes
        if seg == 2 { base = base.filter { $0.group == mixGroup } }
        return base.filter(matches)
    }

    /// Tags split into the user's ordered groups: pose labels, meta labels, styles.
    private var tagGroups: [(id: String, title: String, items: [SideItem])] {
        let shown = labels.filter(matches)
        func group(_ id: String) -> [SideItem] {
            shown.filter { it in
                let style = styleNames.contains(it.name)
                let meta = catalog.isMeta(it.name)
                switch id {
                case "style": return style
                case "meta": return meta && !style
                default: return !meta && !style
                }
            }
        }
        return OrderList.tagGroups.visible.map { (id: $0, title: OrderList.tagGroups.name($0), items: group($0)) }
            .filter { !$0.items.isEmpty }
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

            if seg == 1 {
                HStack {
                    Text(drawerAll ? "All filters" : "Pose labels").font(.headline)
                    Spacer()
                    if drawerAll {
                        Button("Clear") {
                            if var s = current, s.supportsFilters {
                                let sort = s.filter.sort
                                s.filter = FilterState()
                                s.filter.sort = sort
                                onFilter(s)
                            }
                        }
                        .font(.footnote).disabled(!(current?.supportsFilters ?? false) || (current?.filter.activeCount ?? 0) == 0)
                        .accessibilityIdentifier("side-all-clear")
                    } else {
                        Button("Clear") { pick.clear() }
                            .font(.footnote).disabled(pick.tags.isEmpty)
                            .accessibilityIdentifier("side-poses-clear")
                    }
                }
                .padding(.horizontal, 16).padding(.top, 10)
                Picker("Drawer mode", selection: $drawerAll) {
                    Text("Poses").tag(false)
                    Text("All filters").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14).padding(.top, 6)
                .accessibilityIdentifier("side-drawer-mode")
                if !drawerAll {
                    Picker("Scope", selection: $pick.scope) {
                        ForEach(PosePick.scopes.indices, id: \.self) { i in Text(PosePick.scopes[i].1).tag(PosePick.scopes[i].0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14).padding(.top, 6)
                    .accessibilityIdentifier("side-poses-scope")
                }
            }
            if seg == 0 {
                Picker("Version", selection: $ver) {
                    Text("4.5").tag(0)
                    Text("4.5c").tag(4)
                    Text("V4").tag(3)
                    Text("V5").tag(1)
                    Text("V3").tag(2)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .padding(.horizontal, 14).padding(.top, 10)
                .accessibilityIdentifier("side-version")
            }

            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(seg == 1 ? (drawerAll ? "Search all filters" : "Search poses") : "Filter", text: $filter)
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

            if seg == 1 && !drawerAll {
                Picker("Match", selection: $pick.matchAll) {
                    Text("Match any").tag(false)
                    Text("Match all").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14).padding(.top, 8)
                .accessibilityIdentifier("side-poses-mode")
            }

            if seg == 2 {
                MixGroupChips(selected: $mixGroup,
                              counts: Dictionary(grouping: mixes, by: { $0.group ?? "v45" }).mapValues { $0.count })
                    .padding(.horizontal, 14).padding(.top, 8)
            }

            if seg == 1 && drawerAll {
                DrawerAllFilters(current: current, query: filter, onFilter: onFilter)
            } else if let e = err, albums.isEmpty, labels.isEmpty {
                Text(e).font(.footnote).foregroundColor(.secondary).padding()
                Spacer()
            } else {
                List {
                    if seg == 0 {
                        Button { onPick(Source(kind: .global, name: "", v3: v3, v5: ver == 1 ? true : nil, col: col)) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "globe").frame(width: 24)
                                Text(ver == 1 ? "All V5 albums" : (v3 ? "All V3 albums"
                                     : (ver == 3 ? "All V4 albums" : (ver == 4 ? "All 4.5 curated albums" : "All albums"))))
                                Spacer()
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("side-all-albums")
                    }
                    if seg == 1 {
                        if !poseErr.isEmpty { Text(poseErr).font(.footnote).foregroundColor(.secondary) }
                        let shown = poseTags.filter { filter.isEmpty || $0.tag.localizedCaseInsensitiveContains(filter)
                            || $0.combos.contains { c in c.label.localizedCaseInsensitiveContains(filter) } }
                        if shown.isEmpty && poseErr.isEmpty {
                            Text(poseTags.isEmpty ? "Loading labels..." : "No matching labels")
                                .font(.footnote).foregroundColor(.secondary)
                        }
                        PoseBaseRows(rows: shown, pick: pick, query: filter)
                    } else {
                        ForEach(plainItems) { it in row(it) }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }

            HStack(spacing: 10) {
                bottomButton("gearshape", "side-settings", onSettings)
                bottomButton("bookmark", "side-bookmarks", onBookmarks)
                bottomButton("square.grid.2x2", "side-mixcards", onMixCards)
                Spacer()
                Menu {
                    Button("Refresh lists") { Task { await load() } }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 20))
                        .frame(width: 56, height: 44)
                        .background(Color.white.opacity(0.1), in: Capsule())
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .task { await load() }
        .onChange(of: ver) { _ in v3 = ver == 1 || ver == 2; Task { await load() } }
        .task(id: pick.scope) { await loadPoseTags() }
        .onChange(of: pick.scope) { _ in if !pick.tags.isEmpty { pick.apply() } }
        .onChange(of: pick.matchAll) { _ in if pick.tags.count > 1 { pick.apply() } }
        .onReceive(NotificationCenter.default.publisher(for: .openPosesSidebar)) { _ in seg = 1 }
    }

    private func loadPoseTags() async {
        let scope = pick.scope
        poseTags = []
        do {
            let t = try await API.get([PoseBase].self, "/pose_base", ["scope": scope])
            if scope == pick.scope { poseTags = t; poseErr = "" }
        } catch {
            poseErr = "Labels unavailable: " + error.localizedDescription
        }
        await hideStore.load()
    }

    private func bottomButton(_ symbol: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 19))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.1), in: Circle())
        }
        .accessibilityIdentifier(id)
    }

    private func row(_ it: SideItem) -> some View {
        let excluded = seg == 1 && (current?.filter.exclude.contains(it.name) ?? false)
        return HStack(spacing: 8) {
            Button { onPick(source(for: it)) } label: {
                HStack(spacing: 12) {
                    Image(systemName: seg == 0 ? "rectangle.stack" : (seg == 1 ? "tag" : "paintpalette"))
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(it.title ?? it.name).lineLimit(2).strikethrough(excluded)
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
            .accessibilityIdentifier("side-row-" + it.name)
            if seg == 1 {
                Button { onExclude(it.name, v3) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 34, height: 34)
                        .background(excluded ? Color(red: 0.63, green: 0.15, blue: 0.15) : Color.white.opacity(0.1), in: Circle())
                        .foregroundColor(excluded ? .white : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("side-x-" + it.name)
            }
        }
        .listRowBackground(isCurrent(it) ? Color.white.opacity(0.14) : Color.clear)
        .listRowSeparator(.hidden)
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
            return Source(kind: .album, name: it.name, v3: v3, v5: ver == 1 ? true : nil, col: col)
        case 1:
            // a tag picked while an album of the same version is open is scoped to that album
            let pose = (current?.v3 == v3 && (current?.v5 == true) == (ver == 1) && current?.col == col) ? current?.albumName : nil
            return Source(kind: .label, name: it.name, pose: pose, v3: v3, v5: ver == 1 ? true : nil, col: col)
        default:
            return Source(kind: .mix, name: it.name)
        }
    }

    private func isCurrent(_ it: SideItem) -> Bool {
        guard let c = current else { return false }
        switch (seg, c.kind) {
        case (0, .album): return c.name == it.name && c.v3 == v3 && (c.v5 == true) == (ver == 1) && c.col == col
        case (1, .label): return c.name == it.name
        case (2, .mix): return c.name == it.name
        default: return false
        }
    }

    private func load() async {
        err = nil
        API.v5 = ver == 1
        await catalog.load(v3: v3)
        do {
            let poses = try await API.get([Pose].self, v3 ? "/v3poses" : "/poses", col.map { ["col": $0] } ?? [:])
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
        if let any = try? await API.getAny("/styles"), let d = any as? [String: Any], let st = d["styles"] as? [String: Any] {
            styleNames = Set(st.keys)
        }
        await MixStore.shared.load(force: true)
        mixes = MixStore.shared.items.map { SideItem(name: $0.id, count: $0.count, title: $0.name, group: $0.group) }
    }
}
