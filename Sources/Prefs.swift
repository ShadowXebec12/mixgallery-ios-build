import Foundation
import UIKit

extension Notification.Name {
    /// userInfo["paths"]: [String] of images that just received a real (non-meta) label.
    static let imagesLabeled = Notification.Name("imagesLabeled")
    static let restoreSelection = Notification.Name("restoreSelection")
    static let refreshGrid = Notification.Name("refreshGrid")
    /// #87: View menu > Undo (the label sheet no longer has an Undo row)
    static let undoLabels = Notification.Name("undoLabels")
}

// MARK: - What a viewer gesture can do

enum GestureAction: String, CaseIterable, Identifiable {
    case none, share, regen, regenActual, i2i, genSheet, favorite, select, copyName,
         registerCref, registerVibe, queueJob, promptInfo, labels, zoom, close, copyPC, copyImage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Nothing"
        case .share: return "Share sheet"
        case .regen: return "Regen"
        case .regenActual: return "Regen actual"
        case .i2i: return "i2i"
        case .genSheet: return "Generate with options"
        case .favorite: return "Favorite"
        case .select: return "Select"
        case .copyName: return "Copy filename"
        case .registerCref: return "Register as char ref"
        case .registerVibe: return "Register as vibe"
        case .queueJob: return "Queue for later"
        case .promptInfo: return "Prompt info"
        case .labels: return "Labels and quick tags"
        case .zoom: return "Zoom in / out"
        case .close: return "Close viewer"
        case .copyPC: return "Copy to PC clip"
        case .copyImage: return "Copy image to clipboard"
        }
    }
}

enum ViewerGesture: String, CaseIterable, Identifiable {
    case doubleTap, swipeUp, longPress, twoFingerTap, tripleTap

    var id: String { rawValue }
    var key: String { "gesture_" + rawValue }

    var title: String {
        switch self {
        case .doubleTap: return "Double tap"
        case .swipeUp: return "Swipe up"
        case .longPress: return "Long press"
        case .twoFingerTap: return "Two-finger tap"
        case .tripleTap: return "Triple tap"
        }
    }

    var defaultAction: GestureAction {
        switch self {
        case .doubleTap: return .copyName
        case .swipeUp: return .close
        case .longPress: return .genSheet
        case .twoFingerTap: return .select
        case .tripleTap: return .none
        }
    }

    var action: GestureAction {
        GestureAction(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? defaultAction
    }
}

// MARK: - Simple typed preferences (same keys the Settings page edits with @AppStorage)

enum Prefs {
    static func bool(_ key: String, _ fallback: Bool) -> Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool) ?? fallback
    }

    static var tileButtons: Bool { bool("tileButtons", false) }
    static var showFilmstrip: Bool { bool("showFilmstrip", true) }
    static var showViewerStars: Bool { bool("showViewerStars", true) }

    // viewer: edge taps, auto-hide, info chips, quick tag and label buttons
    static let maxQuickTagButtons = 5
    static let defaultQuickTagKeys = "bad,no_name,average,cref,i2i_only"
    static var viewerEdgeTap: Bool { bool("viewerEdgeTap", true) }
    /// Seconds before the viewer controls fade out. 0 = never.
    static var viewerAutoHideSecs: Double {
        (UserDefaults.standard.object(forKey: "viewerAutoHideSecs") as? NSNumber)?.doubleValue ?? 3
    }
    static var chipPose: Bool { bool("viewerChipPose", true) }
    static var chipMix: Bool { bool("viewerChipMix", true) }
    static var chipChar: Bool { bool("viewerChipChar", true) }
    static var chipStyle: Bool { bool("viewerChipStyle", true) }
    /// Viewer chip tap: true = every album, false = narrow this view (Settings > Viewer chips)
    static func chipEverywhere(_ kind: String) -> Bool { bool("chipScope_" + kind, false) }
    static var viewerQuickTags: Bool { bool("viewerQuickTags", true) }
    // step to the next image by itself after one of these is added in the viewer
    static var advanceRate: Bool { bool("viewerAdvanceRate", false) }
    static var advanceFav: Bool { bool("viewerAdvanceFav", false) }
    static var advanceLabel: Bool { bool("viewerAdvanceLabel", false) }
    /// Grid: drop the selection once a batch label / quick tag finished without failures (#78).
    static var clearSelAfterLabel: Bool { bool("clearSelAfterLabel", true) }
    /// Filters toggle: an image leaves the grid as soon as it gets a label (every view).
    static var hideAfterLabel: Bool { bool("hideAfterLabel", false) }
    /// Little badges over grid tiles for chosen labels (e.g. a style label -> "P"), label lowercased -> text.
    static var labelBadges: [String: String] {
        (UserDefaults.standard.dictionary(forKey: "labelBadges") as? [String: String]) ?? [:]
    }
    static func setLabelBadge(_ label: String, _ text: String) {
        var d = labelBadges
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { d[label.lowercased()] = nil } else { d[label.lowercased()] = String(t.prefix(3)) }
        UserDefaults.standard.set(d, forKey: "labelBadges")
        if t.isEmpty { setLabelBadgeColor(label, nil) }
    }
    /// #84: badge background per label (a name from badgeColors), label lowercased -> color name
    static var labelBadgeColors: [String: String] {
        (UserDefaults.standard.dictionary(forKey: "labelBadgeColors") as? [String: String]) ?? [:]
    }
    static func setLabelBadgeColor(_ label: String, _ color: String?) {
        var d = labelBadgeColors
        d[label.lowercased()] = color
        UserDefaults.standard.set(d, forKey: "labelBadgeColors")
    }
    static let badgeColors: [(name: String, bg: UIColor, fg: UIColor)] = [
        ("White", UIColor(white: 0.92, alpha: 0.9), .black),
        ("Yellow", UIColor(red: 0.98, green: 0.78, blue: 0.20, alpha: 0.95), .black),
        ("Red", UIColor(red: 0.89, green: 0.29, blue: 0.29, alpha: 0.95), .white),
        ("Blue", UIColor(red: 0.22, green: 0.54, blue: 0.87, alpha: 0.95), .white),
        ("Green", UIColor(red: 0.39, green: 0.60, blue: 0.13, alpha: 0.95), .white),
        ("Purple", UIColor(red: 0.50, green: 0.47, blue: 0.87, alpha: 0.95), .white),
        ("Pink", UIColor(red: 0.83, green: 0.33, blue: 0.49, alpha: 0.95), .white),
    ]
    static func badgeColor(_ label: String) -> (bg: UIColor, fg: UIColor) {
        let n = labelBadgeColors[label.lowercased()] ?? "White"
        let c = badgeColors.first { $0.name == n } ?? badgeColors[0]
        return (c.bg, c.fg)
    }
    /// The quick tags shown as buttons in the viewer, in the fixed list's order (at most five).
    static var quickTagKeys: [String] {
        let saved = Set(splitList(UserDefaults.standard.string(forKey: "viewerQuickTagKeys") ?? defaultQuickTagKeys, ","))
        return Array(QuickTags.all.map { $0.key }.filter { saved.contains($0) }.prefix(maxQuickTagButtons))
    }
    /// Labels left out of every album, label and search grid (Settings > Always excluded labels).
    static var permaExclude: [String] {
        splitList(UserDefaults.standard.string(forKey: "permaExcludeLabels") ?? "", "\n")
    }
    /// Labels shown as add / remove buttons in the viewer (one per line in the saved text).
    /// #84: labels at the top of the grid long-press menu (Settings > Grid > Long press labels), at most 8
    static var gridMenuLabels: [String] {
        Array(splitList(UserDefaults.standard.string(forKey: "gridMenuLabels") ?? "", "\n").prefix(8))
    }
    static var labelButtons: [String] {
        splitList(UserDefaults.standard.string(forKey: "viewerLabelButtons") ?? "", "\n")
    }
    static func splitList(_ text: String, _ sep: Character) -> [String] {
        text.split(separator: sep).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    static var account: String { UserDefaults.standard.string(forKey: "chargenAccount") ?? "default" }

    /// Launch-argument hooks for the simulator UI tests:
    /// `-uiTestReset` wipes saved settings, `-uiTestSet key=value` stores one typed value.
    static func applyTestHooks() {
        let args = ProcessInfo.processInfo.arguments
        let d = UserDefaults.standard
        if args.contains("-uiTestReset"), let id = Bundle.main.bundleIdentifier {
            d.removePersistentDomain(forName: id)
        }
        for (i, a) in args.enumerated() where a == "-uiTestSet" && i + 1 < args.count {
            let pair = args[i + 1]
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = String(pair[..<eq])
            let value = String(pair[pair.index(after: eq)...])
            // the ordered / hidden lists are string arrays, written as a comma-separated value
            // "dict_<key>=a:b;c:d" -> [String: String] under <key> (#87 tests: labelBadges)
            if key.hasPrefix("dict_") {
                var m: [String: String] = [:]
                for kv in value.split(separator: ";") {
                    let p = kv.split(separator: ":", maxSplits: 1).map(String.init)
                    if p.count == 2 { m[p[0]] = p[1] }
                }
                d.set(m, forKey: String(key.dropFirst(5)))
            }
            else if key.hasPrefix("order_") || key.hasPrefix("hidden_") {
                let parts = value.split(separator: ",").map(String.init).filter { !$0.isEmpty }
                d.set(parts, forKey: key)
            }
            else if let n = Int(value) { d.set(n, forKey: key) }
            else if value == "true" || value == "false" { d.set(value == "true", forKey: key) }
            else { d.set(value, forKey: key) }
        }
    }
}

// MARK: - User-ordered lists (Settings > Order): what shows first

enum OrderList: String, CaseIterable, Identifiable {
    case promptSections, viewerMenu, batchActions, pillBar, tagGroups, tileButtons, gridMenu, drawerGroups, charTabs

    var id: String { rawValue }
    private var key: String { "order_" + rawValue }

    var title: String {
        switch self {
        case .promptSections: return "Prompt sections"
        case .viewerMenu: return "Viewer menu"
        case .batchActions: return "Selection bar buttons"
        case .pillBar: return "Selection pill buttons (off = in More)"
        case .tagGroups: return "Tag groups in the sidebar"
        case .tileButtons: return "Buttons over each image"
        case .gridMenu: return "Grid long press menu (first 6)"
        case .drawerGroups: return "Drawer filter groups (All filters)"
        case .charTabs: return "Character picker tabs"
        }
    }

    /// (id, display name) in the default order.
    var items: [(id: String, name: String)] {
        switch self {
        case .promptSections:
            return [("artist_mix", "Artist mix"), ("character", "Character"), ("male", "Male"), ("body", "Body"),
                    ("pose", "Pose"), ("sex_acts", "Sex acts"), ("face", "Face"), ("clothes", "Clothes"),
                    ("scene", "Scene / background"), ("style", "Style"), ("quality", "Quality"), ("age", "Age"),
                    ("skin", "Skin"), ("skin_tone", "Skin tone"), ("other", "Other")]
        case .viewerMenu:
            return [("promptInfo", "Prompt info"), ("labels", "Labels and quick tags"), ("poseList", "Add to pose list"),
                    ("queueLater", "Queue for later"),
                    ("share", "Share image"), ("save", "Save to Photos"), ("copyPC", "Copy to PC"),
                    ("immich", "Add to Immich album"),
                    ("copyImage", "Copy image"),
                    ("copy", "Copy (name, path, hash)"), ("cref", "Register as char ref"),
                    ("vibe", "Register as vibe"), ("slideshowSpeed", "Slideshow speed"),
                    ("fileInfo", "File info")]
        case .batchActions:
            return [("selectAll", "Select all"), ("clear", "Clear"), ("copy", "Copy"), ("fav", "Fav"), ("rate", "Rate"),
                    ("quickTag", "Quick tag"), ("label", "Add label"), ("removeLabel", "Remove label"),
                    ("gen", "Generate"), ("queueJob", "Queue for job"), ("immich", "Immich"),
                    ("pcClip", "PC clip"), ("save", "Save to Photos"), ("done", "Done")]
        case .pillBar:
            // #93: on = a button on the pill bar, off = an entry in its More menu (both in this order)
            return [("rate", "Rate"), ("fav", "Fav"), ("fix", "Fix"), ("pose", "Pose"), ("body", "Body"),
                    ("gen", "Generate"), ("labels", "Labels"), ("clip", "PC clip"),
                    ("viewSelected", "View selected"), ("slideshow", "Play as slideshow"),
                    ("saveSlides", "Save as slideshow"), ("copy", "Copy names / paths / hashes"),
                    ("queueJob", "Queue for job"), ("immich", "Immich album"), ("save", "Save to Photos"),
                    ("note", "Note"), ("move", "Move on PC"), ("pin", "Pin to top")]
        case .tagGroups:
            return [("pose", "Pose labels"), ("meta", "Meta labels"), ("style", "Styles")]
        case .tileButtons:
            // Same set the web gallery puts over a thumbnail, plus the app's own fav / select / stars.
            return [("fav", "Favorite heart"), ("select", "Select circle"), ("stars", "Star rating"),
                    ("prompt", "P (prompt)"), ("mix", "Mix"), ("body", "B (body)"),
                    ("bodyPose", "B+ (body and pose)"), ("actual", "Act (actual prompt)"),
                    ("female", "F (female box)"), ("male", "M (male box)"),
                    ("name", "Filename"), ("path", "Path")]
        case .gridMenu:
            return [("select", "Select"), ("copyImage", "Copy image"), ("immich", "Add to Immich album"),
                    ("copyName", "Copy filename"), ("copyPath", "Copy path"),
                    ("copyMix", "Copy mix id"), ("copyPrompt", "Copy prompt id"), ("copyHash", "Copy hash"),
                    ("fav", "Favorite"), ("rate5", "Rate 5 stars"), ("regen", "Regen"), ("i2i", "i2i"),
                    ("gen", "Generate with options"), ("addLabel", "Add label"), ("queueLater", "Queue for later"),
                    ("pcClip", "Copy image to PC"),
                    ("save", "Save to Photos"), ("slideshow", "Slideshow from here")]
        case .drawerGroups:
            // same names as the Filters sheet tabs
            return [("Chars", "Chars"), ("Series", "Series"), ("Mixes", "Mixes"), ("Pose", "Pose"), ("Meta", "Meta"),
                    ("Inpaint", "Inpaint"), ("Frame", "Frame"), ("Male", "Male"), ("Body", "Body"), ("Scene", "Scene"),
                    ("Style", "Style"), ("Chunks", "Chunks"), ("Quick", "Quick"), ("Text", "Text"), ("Dates", "Dates")]
        case .charTabs:
            return [("refs", "Refs"), ("favorites", "Favorites"), ("recent", "Recent"), ("genned", "Genned"),
                    ("danbooru", "Danbooru"), ("database", "Database"), ("waifulist", "Waifulist"), ("clips", "Clips")]
        }
    }

    static func gridMenuIcon(_ id: String) -> String {
        switch id {
        case "fav": return "heart"
        case "rate5": return "star"
        case "regen", "gen": return "wand.and.stars"
        case "i2i": return "photo.on.rectangle"
        case "addLabel": return "tag"
        case "pcClip": return "doc.on.clipboard"
        case "copyImage": return "photo.on.rectangle.angled"
        case "queueJob", "queueLater": return "tray.and.arrow.down"
        case "save": return "square.and.arrow.down"
        case "slideshow": return "play.rectangle"
        case "immich": return "photo.on.rectangle.angled"
        default: return "circle"
        }
    }

    /// Ids the user switched off. Order and visibility are stored separately so that hiding an
    /// item and showing it again keeps its place in the list.
    private var hiddenKey: String { "hidden_" + rawValue }

    var hidden: Set<String> {
        let d = UserDefaults.standard
        // #106: Note and Move start in More even when the pill bar was customised before they existed
        if self == .pillBar && !d.bool(forKey: "mig106_pill") {
            if var saved = d.stringArray(forKey: hiddenKey) {
                saved += ["note", "move"].filter { !saved.contains($0) }
                d.set(saved, forKey: hiddenKey)
            }
            d.set(true, forKey: "mig106_pill")
        }
        if self == .pillBar && !d.bool(forKey: "mig107_pill") {      // Pin starts in More too
            if let saved = d.stringArray(forKey: hiddenKey), !saved.contains("pin") { d.set(saved + ["pin"], forKey: hiddenKey) }
            d.set(true, forKey: "mig107_pill")
        }
        return Set(d.stringArray(forKey: hiddenKey) ?? defaultHidden)
    }

    func setHidden(_ ids: Set<String>) { UserDefaults.standard.set(Array(ids), forKey: hiddenKey) }

    func resetHidden() { UserDefaults.standard.removeObject(forKey: hiddenKey) }

    /// Lists that start with most entries off, so the tiles are not covered in buttons by default.
    private var defaultHidden: [String] {
        switch self {
        case .tileButtons: return ["prompt", "mix", "body", "bodyPose", "actual", "female", "male", "name", "path"]
        case .pillBar: return ["viewSelected", "slideshow", "saveSlides", "copy", "queueJob", "immich", "save", "note", "move", "pin"]
        case .gridMenu: return ["copyHash", "fav", "rate5", "regen", "i2i", "gen", "addLabel", "pcClip", "queueJob", "save", "slideshow"]
        default: return []
        }
    }

    /// The order with hidden ids removed - what the UI should actually draw.
    var visible: [String] {
        let off = hidden
        return current.filter { !off.contains($0) }
    }

    /// The switched-off ids in the saved order (the pill bar's More menu)
    var offInOrder: [String] {
        let off = hidden
        return current.filter { off.contains($0) }
    }

    func name(_ id: String) -> String { items.first(where: { $0.id == id })?.name ?? id }

    /// Saved order, with unknown ids dropped. A new default id goes right after the id it follows in the
    /// default list (so "Queue for later" lands under "Add to pose list"), or at the end if that is missing.
    var current: [String] {
        let known = items.map { $0.id }
        var out = (UserDefaults.standard.stringArray(forKey: key) ?? []).filter { known.contains($0) }
        for (n, k) in known.enumerated() where !out.contains(k) {
            if n > 0, let at = out.firstIndex(of: known[n - 1]) { out.insert(k, at: at + 1) } else { out.append(k) }
        }
        return out
    }

    func save(_ ids: [String]) { UserDefaults.standard.set(ids, forKey: key) }
    func reset() { UserDefaults.standard.removeObject(forKey: key) }
}

// MARK: - Images queued for a job (filled by the "Queue for job" action, sent from the Jobs tab)

@MainActor
final class JobQueue: ObservableObject {
    static let shared = JobQueue()
    private static let key = "job_queue_paths"
    private static let modelKey = "job_queue_models"
    @Published private(set) var paths: [String] = []
    /// path -> source model ("v4.5" / "v5" / "v3"), noted when the image was queued (Jobs tab groups by it)
    @Published private(set) var models: [String: String] = [:]

    init() { reload() }

    func reload() {
        paths = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        models = (UserDefaults.standard.dictionary(forKey: Self.modelKey) as? [String: String]) ?? [:]
    }

    private func save() {
        UserDefaults.standard.set(paths, forKey: Self.key)
        UserDefaults.standard.set(models.filter { paths.contains($0.key) }, forKey: Self.modelKey)
    }

    /// The source model of a queued image: its Model label first (V5 / v3 / v4.5), then the view it
    /// was queued from, then its folder; v4.5 when nothing says otherwise.
    static func model(of r: Row?, path: String, v3: Bool = false, v5: Bool = false) -> String {
        let ls = Set((r?.labels ?? []).map { $0.lowercased() })
        if ls.contains("v5") { return "v5" }
        if ls.contains("v3") { return "v3" }
        if ls.contains("v4.5") || ls.contains("v4") { return "v4.5" }
        if v5 { return "v5" }
        if v3 { return "v3" }
        let low = path.lowercased().replacingOccurrences(of: "\\", with: "/")
        if low.contains("/ditto v5/") || low.contains(" v5/") || low.contains("/v5 ") { return "v5" }
        if low.contains("/v3/") || low.contains(" v3/") { return "v3" }
        return "v4.5"
    }

    func model(_ p: String) -> String { models[p] ?? Self.model(of: nil, path: p) }

    /// Returns true when the path was added (false when it was already queued).
    @discardableResult
    func add(_ p: String, model m: String? = nil) -> Bool {
        guard !paths.contains(p) else { return false }
        paths.append(p)
        models[p] = m ?? Self.model(of: nil, path: p)
        save()
        return true
    }

    func add(_ ps: [String]) -> Int {
        var n = 0
        for p in ps where !paths.contains(p) { paths.append(p); models[p] = Self.model(of: nil, path: p); n += 1 }
        save()
        return n
    }

    /// Rows queued from a grid: the model comes from each row's labels / the view.
    func add(rows: [Row], v3: Bool, v5: Bool) -> Int {
        var n = 0
        for r in rows where !paths.contains(r.p) {
            paths.append(r.p)
            models[r.p] = Self.model(of: r, path: r.p, v3: v3, v5: v5)
            n += 1
        }
        save()
        return n
    }

    func remove(at offsets: IndexSet) {
        for i in offsets.sorted(by: >) where i < paths.count { paths.remove(at: i) }
        save()
    }

    func remove(model m: String) {
        paths.removeAll { model($0) == m }
        save()
    }

    func clear() { paths = []; models = [:]; save() }
}

// MARK: - Cross-tab navigation requests (deep links, Shortcuts, Home Screen quick actions)

@MainActor
final class Router: ObservableObject {
    static let shared = Router()
    @Published var tab = 0                 // 0 Albums, 1 Search, 2 Jobs, 3 Wiki, 4 Unlabeled, 5 Mixes (#90)
    @Published var albumsSource: Source?   // set to open a view in the Albums tab
    @Published var wikiAlbum: String?      // set to open an album in the Wiki tab
    @Published var runJobName: String?     // set to run a saved job by title in the Jobs tab

    func handle(_ url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        func q(_ k: String) -> String? { c.queryItems?.first(where: { $0.name == k })?.value }
        let v3 = q("v3") == "1"
        switch c.host {
        case "albums":
            tab = 0
        case "album", "pose":
            tab = 0
            if let n = q("name") { albumsSource = Source(kind: .album, name: n, v3: v3) }
        case "label":
            tab = 0
            if let n = q("name") { albumsSource = Source(kind: .label, name: n, pose: q("pose"), v3: v3) }
        case "search":
            if let s = q("q"), !s.isEmpty {
                tab = 0
                var f = FilterState()
                f.nameq = s
                albumsSource = Source(kind: .global, name: "", v3: v3, filter: f)
            } else {
                tab = 1
            }
        case "jobs":
            tab = 2
        case "job":
            tab = 2
            runJobName = q("name")
        case "wiki":
            tab = 3
            wikiAlbum = q("album")
        case "unlabeled":
            tab = 4
        default:
            break
        }
    }
}

// MARK: - Where the user was last time (survives a crash, a force quit or a relaunch)

/// Remembers the album that was open and which image was at the top of the grid, so the app
/// comes back to the same place instead of an empty screen. Written when the grid stops moving
/// and when the app goes to the background, never on every frame.
enum SessionState {
    private static let sourceKey = "last_source"
    private static let anchorKey = "last_anchor"

    static func saveSource(_ s: Source?) {
        guard let s = s, let data = try? JSONEncoder().encode(s) else {
            UserDefaults.standard.removeObject(forKey: sourceKey)
            return
        }
        UserDefaults.standard.set(data, forKey: sourceKey)
    }

    static func loadSource() -> Source? {
        guard let d = UserDefaults.standard.data(forKey: sourceKey) else { return nil }
        return try? JSONDecoder().decode(Source.self, from: d)
    }

    /// The anchor is the image path at the top of the grid, kept per source so switching albums
    /// and coming back lands in the right spot. One entry per source, capped so it cannot grow.
    /// Stored as "index<TAB>path" (older saves: just the path). The index lets a big album jump
    /// straight back to the spot before that part of it has been fetched.
    static func saveAnchor(_ path: String, index: Int? = nil, for source: Source) {
        guard !path.isEmpty else { return }
        var map = UserDefaults.standard.dictionary(forKey: anchorKey) as? [String: String] ?? [:]
        let value = index.map { String($0) + "\t" + path } ?? path
        let k = key(source)
        map[k] = value
        // #87: past the cap only the views used longest ago are dropped (it used to wipe every
        // other album's spot once a 41st view was opened)
        var order = (UserDefaults.standard.stringArray(forKey: anchorOrderKey) ?? []).filter { $0 != k && map[$0] != nil }
        order.append(k)
        for old in map.keys where !order.contains(old) { order.insert(old, at: 0) }   // saves from before the order list
        while order.count > 300 { map[order.removeFirst()] = nil }
        UserDefaults.standard.set(map, forKey: anchorKey)
        UserDefaults.standard.set(order, forKey: anchorOrderKey)
    }

    private static let anchorOrderKey = "last_anchor_order"

    static func anchorIndex(for source: Source) -> Int? {
        guard let v = (UserDefaults.standard.dictionary(forKey: anchorKey) as? [String: String])?[key(source)],
              let cut = v.firstIndex(of: "\t") else { return nil }
        return Int(v[v.startIndex..<cut])
    }

    static func anchor(for source: Source) -> String? {
        guard let v = (UserDefaults.standard.dictionary(forKey: anchorKey) as? [String: String])?[key(source)]
        else { return nil }
        guard let cut = v.firstIndex(of: "\t") else { return v }
        return String(v[v.index(after: cut)...])
    }

    private static let sortKey = "album_sorts"

    /// The last sort picked in each album / view ("" = default order), reused when it opens again.
    static func saveSort(_ sort: String, for source: Source) {
        var map = UserDefaults.standard.dictionary(forKey: sortKey) as? [String: String] ?? [:]
        map[key(source)] = sort
        if map.count > 200 { map = [key(source): sort] }
        UserDefaults.standard.set(map, forKey: sortKey)
    }

    static func sort(for source: Source) -> String? {
        (UserDefaults.standard.dictionary(forKey: sortKey) as? [String: String])?[key(source)]
    }

    /// One spot per album / label / pose view, not per filter: adding or removing a filter (the x on
    /// a tag) keeps your place instead of jumping to the top. Global search keeps its filters, since
    /// there the filter is the whole view.
    private static func key(_ s: Source) -> String {
        var k = s.identityIgnoringSort
        if k.kind != .global { k.filter = FilterState() }
        // #87: sorted keys, or the same album could get a different key (Swift's key order is random,
        // per launch), so its saved scroll spot / sort was never found again
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        guard let d = try? enc.encode(k) else { return s.title }
        return String(decoding: d, as: UTF8.self)
    }
}
