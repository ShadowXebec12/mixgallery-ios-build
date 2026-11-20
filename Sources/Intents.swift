import AppIntents
import UIKit

// MARK: - Shortcuts app actions (also usable from Siri and the Action Button)

struct AlbumOptions: DynamicOptionsProvider {
    func results() async throws -> [String] {
        try await API.get([Pose].self, "/poses").map { $0.pose }.sorted()
    }
}

struct SavedJobOptions: DynamicOptionsProvider {
    func results() async throws -> [String] {
        await MainActor.run { JobStore.shared.items.map { $0.title } }
    }
}

struct OpenAlbumIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Album"
    static var description = IntentDescription("Opens an album in Mix Gallery.")
    static var openAppWhenRun = true

    @Parameter(title: "Album", optionsProvider: AlbumOptions())
    var album: String

    @MainActor
    func perform() async throws -> some IntentResult {
        Router.shared.tab = 0
        Router.shared.albumsSource = Source(kind: .album, name: album)
        return .result()
    }
}

struct OpenWikiIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Wiki"
    static var description = IntentDescription("Opens the Wiki tab, optionally on one album.")
    static var openAppWhenRun = true

    @Parameter(title: "Album", optionsProvider: AlbumOptions())
    var album: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        Router.shared.tab = 3
        if let a = album, !a.isEmpty { Router.shared.wikiAlbum = a }
        return .result()
    }
}

struct OpenJobsIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Jobs"
    static var description = IntentDescription("Opens the Jobs tab.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Router.shared.tab = 2
        return .result()
    }
}

struct OpenSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "Search Mix Gallery"
    static var description = IntentDescription("Searches every album by filename, or opens the Search tab when left empty.")
    static var openAppWhenRun = true

    @Parameter(title: "Text")
    var text: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            var f = FilterState()
            f.nameq = t
            Router.shared.tab = 0
            Router.shared.albumsSource = Source(kind: .global, name: "", filter: f)
        } else {
            Router.shared.tab = 1
        }
        return .result()
    }
}

struct RunSavedJobIntent: AppIntent {
    static var title: LocalizedStringResource = "Run Saved Job"
    static var description = IntentDescription("Runs one of the jobs saved in the Jobs tab.")
    static var openAppWhenRun = true

    @Parameter(title: "Job", optionsProvider: SavedJobOptions())
    var job: String

    @MainActor
    func perform() async throws -> some IntentResult {
        Router.shared.tab = 2
        Router.shared.runJobName = job
        return .result()
    }
}

struct MixGalleryShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenJobsIntent(),
                    phrases: ["Open jobs in \(.applicationName)"],
                    shortTitle: "Jobs", systemImageName: "list.bullet.rectangle")
        AppShortcut(intent: OpenWikiIntent(),
                    phrases: ["Open the wiki in \(.applicationName)"],
                    shortTitle: "Wiki", systemImageName: "book")
        AppShortcut(intent: OpenSearchIntent(),
                    phrases: ["Search \(.applicationName)"],
                    shortTitle: "Search", systemImageName: "magnifyingglass")
    }
}

// MARK: - Home Screen quick actions (long-press the app icon)

enum QuickActions {
    @MainActor
    static func handle(_ item: UIApplicationShortcutItem) {
        switch item.type {
        case "albums": Router.shared.tab = 0
        case "search": Router.shared.tab = 1
        case "jobs": Router.shared.tab = 2
        case "wiki": Router.shared.tab = 3
        case "unlabeled": Router.shared.tab = 4
        case "mixes": Router.shared.tab = 5
        default: break
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickActions.handle(item) }
        let cfg = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        cfg.delegateClass = SceneDelegate.self
        return cfg
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        QuickActions.handle(shortcutItem)
        completionHandler(true)
    }
}
