import AppKit
import Combine
import Foundation
import MacLensInterface

@MainActor
final class FileActionsModel: ObservableObject {
    @Published private(set) var shown: URL?
    @Published private(set) var apps: [OpenWith.App] = []
    @Published private(set) var tileApps: [OpenWith.App] = []
    @Published private(set) var hasPicture = false
    @Published private(set) var isDownloading = false
    let viewer: ViewerModel
    let files: any FileOperating
    let downloader: any Downloading
    let loader: any ImageLoading
    let recents: RecentsModel
    let pasteboard: NSPasteboard
    weak var window: NSWindow? {
        didSet {
            window?.representedURL = represented
            recorder.watch(window)
        }
    }
    var undoManager: @MainActor () -> UndoManager? = { nil }
    var ask: @MainActor (NSAlert) async -> NSApplication.ModalResponse = { _ in .cancel }
    var isRepeat: @MainActor () -> Bool = { NSApp.currentEvent.map { $0.type == .keyDown && $0.isARepeat } ?? false }
    var chooseFolder: @MainActor (URL) async -> URL? = { _ in nil }
    var chooseFavoriteFolder: @MainActor (URL) async -> URL? = { _ in nil }
    var keyWindow: @MainActor () -> NSWindow? = { NSApp.keyWindow }
    var send: @MainActor (Selector) -> Bool = FileActionsModel.sendToField
    var convert: (@MainActor (URL, String) async throws -> URL?)?
    private let system: OpenWith
    private(set) var looking: Task<Void, Never>?
    private(set) var tileLooking: Task<Void, Never>?
    private(set) var opening: Task<Void, Never>?
    private(set) var working: Task<Void, Never>?
    private(set) var copying: Task<Void, Never>?
    var recentOpening: Task<Void, Never>?
    var importing: Task<Void, Never>?
    var adopting: Task<Void, Never>?
    private(set) var asking = false
    var renaming = false
    var changing: Set<URL> = []
    var pastes = 0
    var imports = 0
    private var following: AnyCancellable?
    private var waking: AnyCancellable?
    private let recorder: RecentRecorder
    private(set) lazy var menu = FileMenu(actions: self)

    init(
        viewer: ViewerModel, files: any FileOperating, downloader: any Downloading, loader: any ImageLoading,
        recents: RecentsModel, pasteboard: NSPasteboard = .general, system: OpenWith = .live
    ) {
        self.viewer = viewer
        self.files = files
        self.downloader = downloader
        self.loader = loader
        self.recents = recents
        recorder = RecentRecorder(viewer: viewer, recents: recents)
        self.pasteboard = pasteboard
        self.system = system
        following = viewer.$index
            .map { [weak viewer] index in viewer.flatMap { ViewerModel.current(files: $0.files, index: index) } }
            .removeDuplicates()
            .sink { [weak self] in self?.follow($0) }
        waking = viewer.resting.filter { $0 }.sink { [weak self] _ in self?.lookUpShown() }
        viewer.$content.map { if case .picture = $0 { true } else { false } }.removeDuplicates().assign(to: &$hasPicture)
        viewer.$fileActions.map { $0.download != nil }.removeDuplicates().assign(to: &$isDownloading)
        undoManager = { [weak self] in self?.window?.undoManager }
        viewer.fileActions.transforms.undoManager = { [weak self] in self?.undoManager() }
        viewer.folders.opensTyped = { [weak self] text in await self?.open(typed: text) ?? false }
        viewer.fileActions.adopt = { [weak self] file in self?.adopt(file) }
        ask = { [weak self] alert in
            guard let window = self?.window else { return alert.runModal() }
            return await withCheckedContinuation { done in alert.beginSheetModal(for: window) { done.resume(returning: $0) } }
        }
        chooseFolder = { [weak self] start in await Self.panel(startingIn: start, prompt: Self.moveTitle, on: self?.window) }
        chooseFavoriteFolder = { [weak self] start in await Self.panel(startingIn: start, prompt: Self.addTitle, on: self?.window) }
    }

    var fileOnDisk: URL? { viewer.isUntitled ? nil : shown }

    var changesFile: Bool { fileOnDisk != nil && !viewer.inArchive }

    private var represented: URL? { viewer.archiveURL ?? fileOnDisk }

    func perform(_ action: Action, repeated: Bool) -> Bool? {
        switch action {
        case .trashWithDelete:
            guard FileActionsOptions.deletesWithDeleteKey.read(viewer.defaults), changesFile else { return nil }
            if !repeated { moveToTrash() }
        case .moveToTrash:
            if !repeated { moveToTrash() }
        case .deleteImmediately:
            if !repeated { deleteImmediately() }
        default:
            return nil
        }
        return true
    }

    func queue(_ work: @escaping @MainActor () async -> Void) {
        let previous = working
        working = Task {
            await previous?.value
            await viewer.edit.writing?()?.value
            await work()
        }
    }

    func clip(_ work: @escaping @MainActor () async -> [NSPasteboardItem]?) {
        copying?.cancel()
        copying = Task {
            guard !Task.isCancelled else { return }
            let items = await work()
            guard !Task.isCancelled else { return }
            guard let items else { return system.beep() }
            pasteboard.clearContents()
            pasteboard.writeObjects(items)
            viewer.messages.show(String(localized: "Copied", table: "FileActions"))
        }
    }

    func beep() { system.beep() }

    func question(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        asking = true
        defer { asking = false }
        return await ask(alert)
    }

    func folder(startingIn start: URL, adding: Bool = false) async -> URL? {
        asking = true
        defer { asking = false }
        return await (adding ? chooseFavoriteFolder : chooseFolder)(start)
    }

    func open(_ file: URL, with app: URL) {
        let system = system
        opening = Task {
            if await !system.open(file, app) { system.beep() }
        }
    }

    func openWithOther(_ file: URL) {
        guard let app = system.chooseApp() else { return }
        open(file, with: app)
    }

    func showInFinder(_ file: URL) { system.reveal([viewer.archiveURL ?? file]) }

    func reload() {
        let reload: @MainActor () -> Void = { [viewer] in viewer.reload() }
        if !viewer.asksToLeave(reload) { reload() }
    }

    func apps(of file: URL) async -> [OpenWith.App] { await system.lookUp(file) }

    func lookUpTile(_ file: URL?) {
        tileLooking?.cancel()
        tileLooking = nil
        if !tileApps.isEmpty { tileApps = [] }
        guard let file else { return }
        tileLooking = Task {
            let found = await apps(of: file)
            guard !Task.isCancelled else { return }
            tileApps = found
        }
    }

    private func follow(_ url: URL?) {
        looking?.cancel()
        looking = nil
        shown = url
        window?.representedURL = represented
        if !apps.isEmpty { apps = [] }
        if viewer.resting.value { lookUpShown() }
    }

    private func lookUpShown() {
        guard looking == nil, let url = shown, !viewer.isUntitled else { return }
        let lookUp = system.lookUp
        looking = Task {
            guard !Task.isCancelled else { return }
            let found = await lookUp(url)
            guard !Task.isCancelled, shown == url else { return }
            if found != apps { apps = found }
        }
    }
}
