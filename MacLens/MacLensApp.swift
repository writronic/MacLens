import AppIntents
import AppKit
import Combine
import MacLensInterface
import MacLensKit
import Sparkle
import SwiftUI

@main
struct MacLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    private let cache = ImageCache(loader: ImageLoader())
    private var limitsFollower: CacheLimitsFollower?
    private let motionPhotoFinder = MotionPhotoFinder()
    private let archiveReader = ArchiveReader()
    private let pictureEditor = PictureEditor()
    private let printing = Printing(metadata: MetadataEditor())
    private static let videoEngine = VideoEngineStore(posterRunning: { running in
        let marker = EngineCrashMarker(defaults: .standard, slot: EngineCrashMarker.posterKey)
        if running { marker.set() } else { marker.clear() }
    })
    private static let thumbnails = makeThumbnails(engine: videoEngine)
    private static let systemRecents = SystemRecents(
        post: { NSDocumentController.shared.noteNewRecentDocumentURL($0) },
        clear: { NSDocumentController.shared.clearRecentDocuments(nil) }
    )
    @StateObject private var recents = RecentsModel(
        defaults: .standard,
        note: { MacLensApp.systemRecents.note($0) },
        clearSystem: { MacLensApp.systemRecents.clear() }
    )
    @StateObject private var favorites = FavoritesModel(defaults: .standard)
    private static let updater = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil
    )
    static let updates = UpdatesModel(
        canCheckForUpdates: updater.updater.publisher(for: \.canCheckForUpdates),
        automaticallyChecks: updater.updater.publisher(for: \.automaticallyChecksForUpdates),
        check: { Self.updater.updater.checkForUpdates() },
        setAutomaticallyChecks: { Self.updater.updater.automaticallyChecksForUpdates = $0 }
    )
    static let about = AboutWindow()
    static let shortcuts = KeyboardShortcutsWindow(edit: { Self.settings.showShortcuts(filter: $0) })
    static let welcome = WelcomeWindow(engine: launchesEngine(in: launchEnvironment) ? settings.videoEngine : VideoEngineRowModel(store: PreviewVideoEngine(), defaults: .standard))
    static let settings = SettingsWindow(
        system: DefaultViewerSystem(
            types: Array(ImageFormats.types),
            archives: ArchiveFormats.types,
            current: { NSWorkspace.shared.urlForApplication(toOpen: $0) },
            set: { try await NSWorkspace.shared.setDefaultApplication(at: $0, toOpen: $1) },
            app: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        ),
        engine: videoEngine,
        updates: updates
    )
    static let batch = BatchWindow(model: BatchModel(
        resizer: BatchResizer(), lister: FolderLister(), loader: ImageLoader(), formats: PictureEditor().writableFormats(),
        defaults: .standard, panels: .system(types: Array(ImageFormats.types))
    ))

    static let launchEnvironment = ProcessInfo.processInfo.environment
    static let viewerTypes = Array(ImageFormats.types.union(VideoFormats.types)) + ArchiveFormats.types

    nonisolated static func launchesEngine(in environment: [String: String]) -> Bool {
        environment["XCTestBundlePath"] == nil
    }

    nonisolated static func startsUpdater(in environment: [String: String]) -> Bool {
        launchesEngine(in: environment) && environment["XCTestConfigurationFilePath"] == nil
    }

    static func startUpdater() {
        guard startsUpdater(in: launchEnvironment) else { return }
        updater.startUpdater()
    }

    private static func makeThumbnails(engine: VideoEngineStore) -> ThumbnailLoader {
        ThumbnailLoader(
            engineChosen: { MacLensApp.engineChosen(.standard) },
            enginePoster: { url, side in try await engine.poster(of: url, side: side) }
        )
    }

    static func cacheLimits(_ defaults: UserDefaults, physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> ImageCache.Limits {
        ImageCache.Limits(
            memory: ViewerOptions.cacheMemory.read(defaults).bytes ?? ImageCache.memoryBudget(physicalMemory: physicalMemory),
            biggestFile: ViewerOptions.biggestFile.read(defaults).bytes,
            biggestSide: ViewerOptions.biggestSize.read(defaults).pixels
        )
    }

    nonisolated static func engineChosen(_ defaults: UserDefaults) -> Bool {
        EngineCrashMarker.choseTheEngine(defaults) && !EngineCrashMarker.isAnyLeftByAnEarlierRun(in: defaults)
    }

    init() {
        Relaunch.finishPendingReset(defaults: .standard, domain: Bundle.main.bundleIdentifier ?? "com.writronic.maclens")
        let launchesEngine = Self.launchesEngine(in: Self.launchEnvironment)
        if launchesEngine {
            EngineCrashMarker.checkAtLaunch(defaults: .standard)
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
                EngineCrashMarker.clearPosterMarker(in: .standard)
            }
        }
        AppearanceMode.applyStored(from: .standard)
        let editor = pictureEditor
        AppDependencyManager.shared.add(dependency: BatchResizer() as any BatchResizing)
        AppDependencyManager.shared.add(dependency: editor as any PictureEditing)
        AppDependencyManager.shared.add(dependency: ImageLoader() as any ImageLoading)
        Task { await MotionPhotoFinder.removeLeftovers() }
        Task { await FileOperations.removeUntitledLeftovers() }
        if launchesEngine {
            Task { _ = try? await ImageLoader.warmUp() }
            Task { await VideoEngineUpdater(store: Self.videoEngine, defaults: .standard).run() }
            let engineCache = cache
            limitsFollower = CacheLimitsFollower(defaults: .standard) { limits in Task { await engineCache.set(limits) } }
        }
    }

    static func bind(
        _ delegate: AppDelegate, open: @escaping @MainActor () -> Void, cache: any ImageCaching, printing: Printing? = nil, archives: any ArchiveReading = ArchiveReader()
    ) {
        delegate.windows.open = open
        delegate.windows.makeViewer = {
            ViewerModel(cache: cache, lister: FolderLister(), watcher: FolderWatcher(), archives: archives, types: viewerTypes, defaults: .standard)
        }
        delegate.windows.chooseFiles = { ViewerModel.askForFiles(types: viewerTypes) }
        delegate.windows.release = { id in Task { await cache.release(id) } }
        delegate.windows.isUntitled = { FileOperations.holdsUntitled($0) }
        delegate.printing = printing
        delegate.removeUntitled = { FileOperations.removeUntitled() }
    }

    static func bindLaunch(
        _ delegate: AppDelegate, environment: [String: String] = launchEnvironment, defaults: UserDefaults = .standard,
        startingUpdater: @escaping @MainActor () -> Void = { MacLensApp.startUpdater() }
    ) {
        guard launchesEngine(in: environment) else { return }
        delegate.windows.whenLaunchEnds(startingUpdater)
        delegate.windowWithNoViewYet = { NSApp.windows.first { $0.styleMask.contains(.titled) && !($0 is NSPanel) && $0.identifier != WelcomeWindow.identifier } }
        delegate.lastFile = { AppDelegate.lastShown(in: defaults) }
        delegate.showsWelcome = { [weak delegate] in
            guard let windows = delegate?.windows, windows.holds else { return }
            Self.welcome.finished = { [weak windows] in windows?.releaseHold() }
            Self.welcome.present(defaults)
        }
    }

    var body: some Scene {
        let _ = Self.bind(delegate, open: { [openWindow] in openWindow(id: ViewerWindows.sceneID) }, cache: cache, printing: printing, archives: archiveReader)
        WindowGroup("MacLens", id: ViewerWindows.sceneID) {
            ViewerRoot(delegate: delegate, types: Self.viewerTypes)
                .environment(\.imageCache, cache)
                .environment(\.folderLister, FolderLister())
                .environment(\.folderWatcher, FolderWatcher())
                .environment(\.fileOperations, FileOperations())
                .environment(\.downloader, Downloader())
                .environment(\.thumbnailLoader, Self.thumbnails)
                .environment(\.metadataEditor, MetadataEditor())
                .environment(\.animationReader, AnimationReader())
                .environment(\.motionPhotoFinder, motionPhotoFinder)
                .environment(\.archiveReader, archiveReader)
                .environment(\.pictureEditor, pictureEditor)
                .environment(\.videoEngine, Self.videoEngine)
                .environmentObject(recents)
        }
        .defaultSize(ViewerWindows.defaultSize)
        .commands {
            CommandGroup(replacing: .toolbar) {}
            ViewerCommands(windows: delegate.windows)
            WindowsCommands(windows: delegate.windows)
            FileCommands(recents: recents)
            FolderCommands(favorites: favorites)
            BarCommands()
            ViewToolsCommands()
            PlaybackCommands()
            Group {
                EditCommands()
                PrintCommands(printing: printing)
                CommandGroup(replacing: .appInfo) {
                    Button { Self.about.show() } label: { Text("About MacLens", tableName: "Settings") }
                    CheckForUpdatesButton(model: Self.updates)
                }
                CommandGroup(replacing: .appSettings) {
                    Button { Self.settings.show() } label: { Text("Settings…", tableName: "Settings") }
                        .shortcut(.settings)
                }
                CommandGroup(replacing: .help) { HelpItems(showShortcuts: { Self.shortcuts.show() }) }
            }
        }
    }
}

@MainActor
final class CacheLimitsFollower {
    private let defaults: UserDefaults
    private let send: @MainActor (ImageCache.Limits) -> Void
    private var sent: ImageCache.Limits?
    private var following: AnyCancellable?

    init(defaults: UserDefaults, send: @escaping @MainActor (ImageCache.Limits) -> Void) {
        self.defaults = defaults
        self.send = send
        update()
        following = defaults.changes { [weak self] in self?.update() }
    }

    private func update() {
        let limits = MacLensApp.cacheLimits(defaults)
        guard limits != sent else { return }
        sent = limits
        send(limits)
    }
}
