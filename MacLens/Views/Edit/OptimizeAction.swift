import Foundation
import MacLensInterface
import os
import SwiftUI
import UniformTypeIdentifiers

final class OptimizedFile {
    let saved: SavedPicture
    let backup: URL
    var place: URL?

    init(saved: SavedPicture, backup: URL, place: URL) {
        self.saved = saved
        self.backup = backup
        self.place = place
    }
}

@MainActor
final class OptimizeAction {
    private static var title: String { String(localized: "Optimize", table: "Edit") }
    private static let log = Logger(subsystem: "com.writronic.maclens", category: "edit")

    func run(_ url: URL, edit: EditModel, actions: FileActionsModel) async {
        actions.queue { [self] in await optimize(url, edit: edit, actions: actions) }
        await actions.working?.value
    }

    private func optimize(_ url: URL, edit: EditModel, actions: FileActionsModel) async {
        let result: SavedPicture?
        do {
            result = try await edit.carryingUndo(of: url) { try await edit.editor.optimize(url) }
        } catch MacLensError.unsupportedFormat {
            return edit.viewer.messages.show(String(localized: "Optimize doesn’t work with animated PNG images.", table: "Edit"))
        } catch {
            return await actions.fail(url, error)
        }
        guard let saved = result else {
            return edit.viewer.messages.show(String(localized: "“\(url.lastPathComponent)” is already as small as it can be.", table: "Edit"))
        }
        guard let backup = saved.backup else { return await actions.fail(url) }
        edit.noteOwnWrite(url)
        let before = await edit.fileBytes(backup) ?? 0
        let after = await edit.fileBytes(url) ?? 0
        let place: URL
        do {
            place = try await trash(backup, of: saved, edit: edit, actions: actions)
        } catch {
            return await actions.fail(url)
        }
        let step = OptimizedFile(saved: saved, backup: backup, place: place)
        actions.register(step, title: Self.title) { [self] in flip(step, edit: edit, actions: $0) }
        let freed = Int64(before - after).formatted(.byteCount(style: .file))
        edit.viewer.messages.show(String(localized: "Saved \(freed)", table: "Edit"))
        if actions.isShown(url) { edit.viewer.reload(forgetting: [url]) }
    }

    private func trash(_ backup: URL, of saved: SavedPicture, edit: EditModel, actions: FileActionsModel) async throws -> URL {
        do {
            return try await actions.files.trash(backup)
        } catch {
            do {
                try await edit.carryingUndo(of: saved.url) { try await edit.editor.swapBack(saved) }
            } catch let failure {
                Self.log.error("Could not put an original back after its trash failed: \(String(describing: failure))")
                await rescue(backup, beside: saved.url, actions: actions)
            }
            edit.noteOwnWrite(saved.url)
            throw error
        }
    }

    private func rescue(_ backup: URL, beside url: URL, actions: FileActionsModel) async {
        do {
            let bytes = try await actions.files.contents(of: backup)
            _ = try await actions.files.add(bytes, named: url.lastPathComponent, to: url.deletingLastPathComponent())
        } catch {
            Self.log.error("Could not copy an original out of its backup: \(String(describing: error))")
        }
    }

    private func flip(_ step: OptimizedFile, edit: EditModel, actions: FileActionsModel) {
        let undo = actions.register(step, title: Self.title) { [self] in flip(step, edit: edit, actions: $0) }
        actions.queue { [self] in
            let url = step.saved.url
            do {
                if let place = step.place {
                    try await actions.files.move(place, to: step.backup)
                    step.place = nil
                    try await edit.carryingUndo(of: url) { try await edit.editor.swapBack(step.saved) }
                } else {
                    try await edit.carryingUndo(of: url) { try await edit.editor.swapBack(step.saved) }
                    step.place = try await trash(step.backup, of: step.saved, edit: edit, actions: actions)
                }
            } catch {
                undo?.removeAllActions(withTarget: step)
                return await actions.fail(url, error)
            }
            edit.noteOwnWrite(url)
            if actions.isShown(url) { edit.viewer.reload(forgetting: [url]) }
        }
    }
}

extension EditModel {
    var canOptimize: Bool {
        guard canSaveAs, sizing == nil, !isEdited, !contactSheetShows, !viewer.isUntitled, !viewer.inArchive, let url = viewer.current, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .png) || type.conforms(to: .gif) || type.conforms(to: .jpeg)
    }

    @discardableResult
    func optimize(_ actions: FileActionsModel) -> Task<Void, Never>? {
        guard canOptimize, let url = viewer.current else { return nil }
        let action = optimizer
        holdSaving(true)
        return Task {
            await action.run(url, edit: self, actions: actions)
            holdSaving(false)
        }
    }
}

struct OptimizeItem: View {
    let edit: EditModel?
    let actions: FileActionsModel?
    private let enabled: Bool

    init(edit: EditModel?, actions: FileActionsModel?, viewer: ViewerModel?) {
        self.edit = edit
        self.actions = actions
        enabled = viewer != nil && actions != nil && edit?.canOptimize == true
    }

    var body: some View {
        Button { if let edit, let actions { edit.optimize(actions) } } label: { Text("Optimize", tableName: "Edit") }
            .disabled(!enabled)
            .help(Text("Optimize works with PNG, GIF and JPEG images.", tableName: "Edit"))
    }
}
