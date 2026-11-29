import Foundation
import MacLensInterface

struct ArchivesViewerState {
    var session: ArchiveSession?
    var askPassword: @MainActor (String, Bool) async -> String? = { _, _ in nil }
}

extension ViewerModel {
    var documentURL: URL? {
        if let session = archives.session { return session.opened.archive }
        return !isUntitled && files.indices.contains(index) ? files[index] : nil
    }

    var archiveURL: URL? { archives.session?.opened.archive }

    var folderURL: URL? { archiveURL?.deletingLastPathComponent() ?? folder }

    var shownEntry: String? {
        guard let pages = archives.session?.opened.pages, pages.indices.contains(index) else { return nil }
        return pages[index].entry
    }

    var inArchive: Bool { archives.session != nil }

    func archivePage(at url: URL) -> ArchivePage? { archives.session?.page(at: url) }

    func isWaiting(_ page: URL) -> Bool { archives.session?.isUndecided(page) ?? false }

    func showsPage(_ url: URL) -> Bool { inArchive && current == url }

    func showsFile(_ url: URL) -> Bool { current?.standardizedFileURL.path == url.standardizedFileURL.path }

    func pageIndex(of url: URL, at entry: String? = nil) -> Int? {
        guard let session = archives.session else { return nil }
        let path = url.standardizedFileURL.path
        if session.opened.archive.standardizedFileURL.path == path { return entry.flatMap(session.index(of:)) ?? index }
        return files.firstIndex { $0.standardizedFileURL.path == path }
    }

    var canStepArchive: Bool { !searching && !isCropping && documentURL != nil }

    func recordShown() {
        if let session = archives.session {
            history.record(session.opened.archive, page: session.opened.pages[index].entry)
        } else {
            history.record(files[index])
        }
    }

    func visitPage(of archive: URL, at entry: String, undoing before: ViewHistory) {
        opening?.cancel()
        let path = archive.standardizedFileURL.path
        guard let session = archives.session, session.opened.archive.standardizedFileURL.path == path, let found = session.index(of: entry) else {
            return open(archive, at: entry, undoing: before)
        }
        if found != index { session.waiting = nil }
        go(to: found, forward: found > index)
    }

    func openArchive(_ url: URL, at entry: String?, undoing before: ViewHistory?) async {
        let opened: OpenedArchive
        let byFolder = ArchivesOptions.sortsArchivePagesByFolder.read(defaults)
        do {
            guard let found = try await openAsking(url, at: entry, byFolder: byFolder) else {
                if !Task.isCancelled, let before { history = before }
                resumeAfterFailedOpen()
                return
            }
            opened = found
        } catch {
            fail(.archive, url, error)
            resumeAfterFailedOpen()
            return
        }
        guard !Task.isCancelled else {
            await reader.close(opened)
            return
        }
        let session = ArchiveSession(opened, byFolder: byFolder, reader: reader, cache: cache)
        session.following = defaults.changes { [weak self] in
            self?.followStoredPageOrder()
        }
        loading?.cancel()
        watching?.cancel()
        watching = nil
        dropRefresh()
        if isUntitled { fileActions.untitled = nil }
        keepUntilWritten(archives.session)
        archives.session = session
        folders.chosen = nil
        files = session.files
        index = opened.start
        page = 0
        pageCount = 1
        forward = true
        folder = nil
        kept = []
        resetOrientation()
        if before == nil { recordShown() } else { history.settle(opened.archive, page: opened.pages[index].entry) }
        show()
        retitle()
        listen(to: session)
    }

    private func openAsking(_ url: URL, at entry: String?, byFolder: Bool) async throws -> OpenedArchive? {
        let order = listOrder(for: url)
        var password: String?
        while true {
            do {
                return try await reader.open(url, at: entry, password: password, order: order, byFolder: byFolder)
            } catch let error as MacLensError where error == .passwordRequired || error == .wrongPassword {
                guard !Task.isCancelled else { return nil }
                if case .loading = content { content = settled }
                let typed = await archives.askPassword(url.lastPathComponent, error == .wrongPassword)
                guard let typed, !Task.isCancelled else { return nil }
                password = typed
                startLoading()
            }
        }
    }

    private func followStoredPageOrder() {
        guard let session = archives.session, ArchivesOptions.sortsArchivePagesByFolder.read(defaults) != session.byFolder else { return }
        resortArchive()
    }

    func resortArchive() {
        guard let session = archives.session else { return }
        let byFolder = ArchivesOptions.sortsArchivePagesByFolder.read(defaults)
        session.byFolder = byFolder
        let order = listOrder(for: session.opened.archive)
        let reader = reader
        let pages = session.opened.pages
        session.sorting?.cancel()
        session.sorting = Task { [weak self, weak session] in
            let sorted = await Self.ordering(pages, with: reader, order: order, byFolder: byFolder)
            guard !Task.isCancelled, let self, let session, archives.session === session else { return }
            await apply(sorted, to: session)
        }
    }

    @concurrent private nonisolated static func ordering(_ pages: [ArchivePage], with reader: any ArchiveReading, order: FolderOrder, byFolder: Bool) async -> [ArchivePage] {
        reader.ordered(pages, order: order, byFolder: byFolder)
    }

    private func apply(_ sorted: [ArchivePage], to session: ArchiveSession) async {
        let pages = session.opened.pages
        guard sorted != pages, sorted.count == pages.count, pages.indices.contains(index),
              let shown = sorted.firstIndex(where: { $0.position == pages[index].position }) else { return }
        session.reorder(sorted)
        files = session.files
        index = shown
        retitle()
        if partnerOutOfStep() { return show() }
        let window = keptWindow()
        let urls = Set(window.map(\.url))
        guard urls != kept else { return }
        kept = urls
        await cache.keep(window, for: windows.id)
    }

    func leaveArchive() {
        guard let session = archives.session else { return }
        keepUntilWritten(session)
        archives.session = nil
    }

    private func keepUntilWritten(_ session: ArchiveSession?) {
        guard let session, let writing = edit.writing?() else { return }
        Task { await writing.value; withExtendedLifetime(session) {} }
    }

    func waits(for target: Int, at wrapped: Int, forward: Bool, lastPage: Bool) -> Bool {
        guard let session = archives.session else { return false }
        if let waiting = session.waiting {
            if (target > index) == (waiting.target > index) { return true }
            session.waiting = nil
        }
        let url = files[wrapped]
        guard session.isUndecided(url) else { return false }
        loading?.cancel()
        if case .loading = content {} else { settled = content }
        content = .loading
        session.waiting = ArchiveSession.Wait(target: target, page: url, forward: forward, lastPage: lastPage)
        return true
    }

    func endWait() {
        guard let session = archives.session, session.waiting != nil else { return }
        session.waiting = nil
        show()
    }

    func holdsPage() -> Bool {
        guard let session = archives.session else { return false }
        if session.waiting != nil { return true }
        let url = files[index]
        guard session.isUnreadable(url) else { return false }
        loading?.cancel()
        content = .cannotOpen(name: url.lastPathComponent, error: session.failure(of: url))
        return true
    }

    private func listen(to session: ArchiveSession) {
        let events = session.opened.events
        session.listening = Task { [weak self, weak session] in
            for await event in events {
                guard let self, let session else { return }
                await self.arrived(event, in: session)
            }
        }
    }

    private func arrived(_ event: ArchiveEvent, in session: ArchiveSession) async {
        guard archives.session === session else { return }
        switch event {
        case .read(let entry): session.read(entry)
        case .unreadable(let entry): session.failed(entry)
        case .finished:
            session.finished()
            return
        case .stopped, .diskFull:
            let waited = session.waiting != nil
            if event == .diskFull { session.stoppedOnFullDisk() } else { session.stopped() }
            if waited { show() }
        }
        if let wait = session.waiting, !session.isUndecided(wait.page) {
            session.waiting = nil
            go(to: wait.target, forward: wait.forward, lastPage: wait.lastPage)
        }
        if partnerOutOfStep() { return show() }
        let window = keptWindow()
        let urls = Set(window.map(\.url))
        guard urls != kept else { return }
        kept = urls
        await cache.keep(window, for: windows.id)
    }
}
