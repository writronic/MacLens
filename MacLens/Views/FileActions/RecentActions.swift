import AppKit
import Combine
import Foundation
import MacLensInterface

@MainActor
final class RecentRecorder {
    private var last: URL?
    private var waiting: URL?
    private var page: (archive: URL, entry: String)?
    private var closing: AnyCancellable?
    private var subscriptions: [AnyCancellable] = []
    private let recents: RecentsModel
    private weak var viewer: ViewerModel?

    init(viewer: ViewerModel, recents: RecentsModel) {
        self.recents = recents
        self.viewer = viewer
        subscriptions = [
            viewer.$content
                .compactMap { content -> URL? in
                    switch content {
                    case .picture(_, let request): request.url.standardizedFileURL
                    case .video(let url): url.standardizedFileURL
                    default: nil
                    }
                }
                .sink { [weak self, weak viewer] shown in
                    guard let self, let viewer else { return }
                    let archive = viewer.archiveURL?.standardizedFileURL
                    if let archive, let entry = viewer.shownEntry { page = (archive, entry) }
                    waiting = archive ?? shown
                    if viewer.resting.value { record() }
                },
            viewer.resting.filter { $0 }.sink { [weak self] _ in self?.record() },
            viewer.$archives.map { $0.session.map { ObjectIdentifier($0) } }.removeDuplicates().sink { [weak self] _ in
                self?.flush()
                self?.page = nil
            },
            viewer.$lastFolderChange.dropFirst().compactMap { $0 }.sink { [weak self] change in
                guard let self, case .files(let renamed, _) = change, !renamed.isEmpty else { return }
                last = last.map { FolderReconcile.moved($0, by: renamed).standardizedFileURL }
                waiting = waiting.map { FolderReconcile.moved($0, by: renamed).standardizedFileURL }
                recents.rename(renamed)
            },
            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
                self?.record()
                self?.flush()
            },
        ]
    }

    func watch(_ window: NSWindow?) {
        closing = window.map { window in
            NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
                .filter { [weak window] in $0.object as? NSWindow === window }
                .sink { [weak self] _ in
                    self?.record()
                    self?.flush()
                }
        }
    }

    private func record() {
        guard let url = waiting, url != last, let viewer else { return }
        last = url
        if !viewer.isUntitled { recents.record(url) }
    }

    private func flush() {
        if let page { recents.setPage(page.entry, of: page.archive) }
    }
}

@MainActor
final class SystemRecents {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let settle = Duration.milliseconds(500)

    private var pending: (url: URL, wait: Task<Void, Never>)?
    private var quitting: AnyCancellable?
    private let sleep: Sleep
    private let post: (URL) -> Void
    private let clearList: () -> Void

    init(
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }, center: NotificationCenter = .default,
        post: @escaping (URL) -> Void, clear: @escaping () -> Void
    ) {
        self.sleep = sleep
        self.post = post
        clearList = clear
        quitting = center.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in self?.flush() }
    }

    func note(_ url: URL) {
        pending?.wait.cancel()
        pending = (url, Task { [weak self, sleep] in
            try? await sleep(Self.settle)
            guard !Task.isCancelled else { return }
            self?.flush()
        })
    }

    func clear() {
        pending?.wait.cancel()
        pending = nil
        clearList()
    }

    private func flush() {
        guard let (url, wait) = pending else { return }
        wait.cancel()
        pending = nil
        post(url)
    }
}

extension FileActionsModel {
    func openRecent(_ url: URL) {
        let viewer = viewer
        let recents = recents
        recentOpening?.cancel()
        viewer.presses += 1
        viewer.stepping?.cancel()
        let press = viewer.presses
        recentOpening = Task {
            let found = await viewer.lister.exists(url)
            guard !Task.isCancelled, press == viewer.presses else { return }
            viewer.open(url)
            if !found { recents.remove(url) }
        }
    }

    func togglePin(_ document: URL? = nil) {
        guard let file = document ?? viewer.documentURL else { return }
        if recents.list.isPinned(file) { recents.unpin(file) } else { recents.pin(file) }
    }

    func walkRecent(forward: Bool) {
        let viewer = viewer
        let recents = recents
        recentOpening?.cancel()
        viewer.presses += 1
        viewer.stepping?.cancel()
        let press = viewer.presses
        recentOpening = Task {
            while let next = recents.walkTarget(from: viewer.documentURL, forward: forward) {
                let exists = await viewer.lister.exists(next)
                guard !Task.isCancelled, press == viewer.presses else { return }
                guard exists else {
                    recents.remove(next)
                    continue
                }
                guard !viewer.asksToLeave({ self.walkRecent(forward: forward) }) else { return }
                recents.hold(next)
                let document = viewer.documentURL
                viewer.open(next)
                await viewer.opening?.value
                guard !Task.isCancelled else { return }
                if viewer.documentURL == document { recents.refuse(next, at: document, forward: forward) }
                return
            }
        }
    }
}
