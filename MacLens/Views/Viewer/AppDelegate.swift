import AppKit
import Combine
import CoreServices
import Foundation
import MacLensInterface

final class AppDelegate: NSObject, NSApplicationDelegate {
    var windows = ViewerWindows()
    var windowWithNoViewYet: @MainActor () -> NSWindow? = { nil }
    var batch: BatchModel?
    var confirmQuit: @MainActor () -> Bool = AppDelegate.askToQuit
    let edits = NSHashTable<EditModel>.weakObjects()
    let actions = NSHashTable<FileActionsModel>.weakObjects()
    weak var inspector: InspectorModel?
    var printing: Printing?
    var editor: (any PictureEditing)?
    var replyToQuit: @MainActor (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
    var archiveQuitCap = Duration.seconds(2)
    var archives: (any ArchiveReading)? {
        didSet {
            guard !swept, let archives else { return }
            swept = true
            Task { await archives.sweep() }
        }
    }
    var lastFile: @MainActor () -> RecentFiles.Entry? = { nil }
    var showsWelcome: @MainActor () -> Void = {}
    var removeUntitled: () -> Void = {}
    private(set) var reopening: Task<Void, Never>?
    private var dock: DockProgress?
    private var swept = false
    private var waitingForWrites = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(openDocuments(_:withReplyEvent:)), forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
    }

    @objc func openDocuments(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let list = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.coerce(toDescriptorType: DescType(typeAEList)), list.numberOfItems > 0 else { return }
        application(NSApp, open: (1...list.numberOfItems).compactMap { list.atIndex($0)?.fileURLValue })
    }

    @objc func newWindowForTab(_ sender: Any?) {
        windows.newTab()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = batch ?? MacLensApp.batch.model
        batch = model
        MacLensApp.bindLaunch(self)
        finishLaunching()
        dock = DockProgress(model: model, defaults: .standard, tile: DockProgress.Tile(
            show: { NSApp.dockTile.contentView = $0 }, display: { NSApp.dockTile.display() }
        ))
        Task { [self] in showsWelcome() }
    }

    func finishLaunching() {
        let windowComing = windowWithNoViewYet() != nil
        if !windows.routed, lastFile() == nil || !windowComing && !windows.attachedOnce { windows.endLaunch() }
        windows.finishLaunching(windowComing: windowComing) { [self] viewer in
            guard viewer.files.isEmpty, let last = lastFile() else { return }
            let opened = viewer.opened
            reopening = Task { [weak viewer, windows] in
                guard let lister = viewer?.lister, await lister.exists(last.url), let viewer, viewer.opened == opened, viewer.files.isEmpty else { return windows.endLaunch() }
                viewer.open(last.url, at: last.page)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if waitingForWrites || edits.allObjects.contains(where: \.showsSheet) || actions.allObjects.contains(where: \.asking) || inspector?.asking == true { return .terminateCancel }
        if batch?.state == .running, !confirmQuit() { return .terminateCancel }
        let quitting: @MainActor () -> Void = { [batch] in batch?.cancel() }
        inspector?.commitsTyping.send()
        guard !writes.isEmpty else { return askEdited(edits.allObjects, quitting) }
        waitingForWrites = true
        let seen = inspector?.presenting
        Task { [self] in
            await writesFinished(after: seen)
            waitingForWrites = false
            reply(askEdited(edits.allObjects, quitting))
        }
        return .terminateLater
    }

    private var writes: [Task<Void, Never>] {
        edits.allObjects.compactMap(\.working) + actions.allObjects.compactMap(\.working) + [inspector?.writing, printing?.saving].compactMap { $0 }
    }

    private func writesFinished(after pressed: Task<Void, Never>?) async {
        var seen = pressed
        var running: [Task<Void, Never>]
        repeat {
            running = writes
            for task in running { await task.value }
            if let alert = inspector?.presenting, alert != seen {
                seen = alert
                await alert.value
                running = []
            }
        } while running != writes
    }

    private func askEdited(_ models: [EditModel], _ quitting: @escaping @MainActor () -> Void) -> NSApplication.TerminateReply {
        let edited = models.filter(\.asksAtClose)
        guard let edit = edited.first else {
            quitting()
            return drainingBatch()
        }
        if let window = edit.window, window.isMiniaturized || window.tabGroup.map({ $0.selectedWindow !== window }) == true { windows.show(window) }
        return edit.quitReply { [self] allowed in
            guard allowed else { return replyToQuit(false) }
            reply(askEdited(Array(edited.dropFirst()), quitting))
        }
    }

    private func reply(_ answer: NSApplication.TerminateReply) {
        switch answer {
        case .terminateNow: replyToQuit(true)
        case .terminateCancel: replyToQuit(false)
        default: break
        }
    }

    private func drainingBatch() -> NSApplication.TerminateReply {
        guard batch?.isRunning == true, let drain = batch?.run else { return closingArchives() }
        Task { [self] in
            await drain.value
            if closingArchives() == .terminateNow { replyToQuit(true) }
        }
        return .terminateLater
    }

    private func closingArchives() -> NSApplication.TerminateReply {
        guard let archives else { return .terminateNow }
        let once = Once()
        let cap = Task { [replyToQuit, archiveQuitCap] in
            guard (try? await Task.sleep(for: archiveQuitCap)) != nil else { return }
            once.run { replyToQuit(true) }
        }
        Task { [replyToQuit] in
            await archives.closeAll()
            cap.cancel()
            once.run { replyToQuit(true) }
        }
        return .terminateLater
    }

    @MainActor private final class Once {
        private var spent = false

        func run(_ body: @MainActor () -> Void) {
            guard !spent else { return }
            spent = true
            body()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        editor?.discardBackups()
        removeUntitled()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        windows.route(urls)
    }

    static func lastShown(in defaults: UserDefaults) -> RecentFiles.Entry? {
        guard SettingsOptions.reopensLastFile.read(defaults) else { return nil }
        let recents = RecentsModel(defaults: defaults, note: { _ in }, clearSystem: {})
        return recents.keeps ? recents.list.lastShown : nil
    }

    private static func askToQuit() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "A batch resize is in progress.", table: "Batch")
        alert.informativeText = String(localized: "If you quit now, MacLens stops after the pictures it is working on.", table: "Batch")
        alert.addButton(withTitle: String(localized: "Cancel", table: "Batch"))
        alert.addButton(withTitle: String(localized: "Quit", table: "Batch")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}
