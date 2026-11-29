import AppKit
import Combine
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

@MainActor
final class StartActions: ObservableObject {
    @Published private(set) var lastFile: RecentFiles.Entry?
    @Published private(set) var canPaste: Bool
    private(set) var checking: Task<Void, Never>?
    private(set) var opening: Task<Void, Never>?
    private let actions: FileActionsModel
    private var subscriptions: [AnyCancellable] = []

    init(actions: FileActionsModel, center: NotificationCenter = .default) {
        self.actions = actions
        canPaste = actions.pasteboard.holdsPasteable
        subscriptions = [
            actions.recents.$list.dropFirst().sink { [weak self] list in
                guard let self else { return }
                check(candidate(in: list))
            },
            actions.recents.$kept.dropFirst().sink { [weak self] _ in
                guard let self else { return }
                check(candidate(in: self.actions.recents.list))
            },
            center.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in
                self?.refresh()
            },
            center.publisher(for: NSWindow.didBecomeKeyNotification).sink { [weak self] note in
                guard let self, let window = self.actions.window, (note.object as? NSWindow) === window else { return }
                refresh()
            },
        ]
    }

    func refresh() {
        let pasteable = actions.pasteboard.holdsPasteable
        if canPaste != pasteable { canPaste = pasteable }
        check(candidate(in: actions.recents.list))
    }

    func openLast() {
        guard let entry = lastFile else { return }
        let viewer = actions.viewer
        opening?.cancel()
        opening = Task { [weak self] in
            let found = await viewer.lister.exists(entry.url)
            guard !Task.isCancelled, let self else { return }
            if found {
                viewer.open(entry.url, at: entry.page)
            } else {
                actions.openRecent(entry.url)
                refresh()
            }
        }
    }

    func paste() {
        if canPaste { actions.paste() }
    }

    private func candidate(in list: RecentFiles) -> RecentFiles.Entry? {
        actions.recents.keeps ? list.lastShown : nil
    }

    private func check(_ candidate: RecentFiles.Entry?) {
        checking?.cancel()
        guard let candidate else {
            checking = nil
            if lastFile != nil { lastFile = nil }
            return
        }
        if let last = lastFile, last.url != candidate.url { lastFile = nil }
        let lister = actions.viewer.lister
        checking = Task { [weak self] in
            guard !Task.isCancelled, case .empty? = self?.actions.viewer.content else { return }
            let found = await lister.exists(candidate.url)
            guard !Task.isCancelled else { return }
            self?.lastFile = found ? candidate : nil
        }
    }
}

extension NSPasteboard {
    var holdsPasteable: Bool {
        canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || canReadItem(withDataConformingToTypes: [UTType.png, .tiff, .utf8PlainText].map(\.identifier))
    }
}
