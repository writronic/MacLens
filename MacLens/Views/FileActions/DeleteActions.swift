import AppKit
import Foundation
import MacLensInterface

final class TrashedFile {
    let file: URL
    var place: URL?
    var shows: Bool

    init(_ file: URL, place: URL? = nil, shows: Bool = false) {
        self.file = file
        self.place = place
        self.shows = shows
    }
}

extension FileActionsModel {
    static var moveToTrashTitle: String { String(localized: "Move to Trash", table: "FileActions") }

    func moveToTrash(_ file: URL? = nil) {
        guard !editsText(#selector(NSResponder.deleteToBeginningOfLine(_:))), !asking, !isRepeat() else { return }
        guard !viewer.inArchive, !asksToLeave(file, { self.moveToTrash(file) }) else { return }
        queue { [self] in
            guard let target = await landed(file) else { return }
            await trash(target)
        }
    }

    func deleteImmediately(_ file: URL? = nil) {
        guard !editsText(nil), !asking, !isRepeat() else { return }
        guard !viewer.inArchive, !asksToLeave(file, { self.deleteImmediately(file) }) else { return }
        queue { [self] in
            guard let target = await landed(file) else { return }
            if FileActionsOptions.confirmsDeleteImmediately.read(viewer.defaults) {
                let title = String(localized: "Are you sure you want to delete “\(target.lastPathComponent)”?", table: "FileActions")
                guard await question(Self.deleting(title)) == .alertFirstButtonReturn else { return }
            }
            await erase(target)
        }
    }

    func landed(_ file: URL?) async -> URL? {
        guard let target = file ?? fileOnDisk, isShown(target) else { return file }
        if case .picture(_, let request) = viewer.content, !viewer.showsFile(request.url) { await viewer.loading?.value }
        return isShown(target) ? target : nil
    }

    func asksToLeave(_ file: URL?, _ move: @escaping @MainActor () -> Void) -> Bool {
        guard file.map(isShown) ?? true else { return false }
        return viewer.asksToLeave(move)
    }

    private func editsText(_ selector: Selector?) -> Bool {
        guard let window = viewer.chordWindow(), TextFocus.isEditing(window), let responder = window.firstResponder else { return false }
        if let selector { NSApp.sendAction(selector, to: responder, from: nil) }
        return true
    }

    private func trash(_ file: URL) async {
        let name = file.lastPathComponent
        if FileActionsOptions.confirmsTrash.read(viewer.defaults) {
            let alert = NSAlert()
            alert.messageText = String(localized: "Are you sure you want to move “\(name)” to the Trash?", table: "FileActions")
            alert.addButton(withTitle: Self.moveToTrashTitle)
            alert.addButton(withTitle: String(localized: "Cancel", table: "FileActions"))
            guard await question(alert) == .alertFirstButtonReturn else { return }
        }
        let shows = isShown(file)
        let place: URL
        do {
            place = try await files.trash(file)
        } catch MacLensError.cannotTrash {
            let title = String(localized: "The item “\(name)” will be deleted immediately.", table: "FileActions")
            guard await question(Self.deleting(title)) == .alertFirstButtonReturn else { return }
            return await erase(file)
        } catch {
            return await fail(file)
        }
        await relist()
        let trashed = TrashedFile(file, place: place, shows: shows)
        register(trashed) { $0.putBack(trashed) }
        viewer.messages.show(String(localized: "Moved to Trash", table: "FileActions"))
    }

    private func putBack(_ trashed: TrashedFile) {
        let again = TrashedFile(trashed.file)
        let undo = register(again) { $0.trashAgain(again) }
        queue { [self] in
            guard let place = trashed.place else { return }
            do {
                try await files.move(place, to: trashed.file)
            } catch {
                undo?.removeAllActions(withTarget: again)
                return await fail(trashed.file)
            }
            if trashed.shows {
                viewer.adopt(trashed.file)
                await viewer.opening?.value
            } else {
                await relist()
            }
        }
    }

    private func trashAgain(_ trashed: TrashedFile) {
        let undo = register(trashed) { $0.putBack(trashed) }
        queue { [self] in
            trashed.shows = isShown(trashed.file)
            do {
                trashed.place = try await files.trash(trashed.file)
            } catch {
                undo?.removeAllActions(withTarget: trashed)
                return await fail(trashed.file)
            }
            await relist()
        }
    }

    @discardableResult
    func register(_ target: AnyObject, title: String = moveToTrashTitle, _ handler: @escaping @MainActor (FileActionsModel) -> Void) -> UndoManager? {
        guard let undo = undoManager() else { return nil }
        undo.registerStep(target, title: title) { [weak self] in if let self { handler(self) } }
        return undo
    }

    private func erase(_ file: URL) async {
        do {
            try await files.deleteImmediately(file)
        } catch {
            return await fail(file)
        }
        await relist()
        viewer.messages.show(String(localized: "Deleted", table: "FileActions"))
    }

    func relist() async {
        viewer.refresh(renamed: [:])
        await viewer.settledRefresh()
    }

    func isShown(_ file: URL) -> Bool { shown?.standardizedFileURL.path == file.standardizedFileURL.path }

    func fail(_ file: URL, _ error: (any Error)? = nil) async {
        let alert = NSAlert()
        alert.messageText = String(localized: "MacLens can’t change “\(file.lastPathComponent)”.", table: "FileActions")
        if let error = error as? MacLensError, [.diskFull, .noPermission].contains(error) { alert.informativeText = error.writeReason }
        alert.addButton(withTitle: String(localized: "OK"))
        _ = await question(alert)
    }

    private static func deleting(_ title: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = String(localized: "You can’t undo this action.", table: "FileActions")
        alert.addButton(withTitle: String(localized: "Delete", table: "FileActions")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel", table: "FileActions"))
        return alert
    }
}

extension UndoManager {
    func registerStep(_ target: AnyObject, title: String, _ handler: @escaping @MainActor () -> Void) {
        let owns = groupingLevel == 0 && !isUndoing && !isRedoing
        let byEvent = groupsByEvent
        if owns {
            groupsByEvent = false
            beginUndoGrouping()
        }
        registerUndo(withTarget: target) { _ in handler() }
        setActionName(title)
        if owns {
            endUndoGrouping()
            groupsByEvent = byEvent
        }
    }
}
