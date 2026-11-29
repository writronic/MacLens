import Foundation
import MacLensInterface

final class ConvertedFile {
    var here: URL
    var away: URL
    var place: URL

    init(here: URL, away: URL, place: URL) {
        self.here = here
        self.away = away
        self.place = place
    }
}

extension FileActionsModel {
    private static var convertTitle: String { String(localized: "Convert", table: "Edit") }

    func fillConvert(from edit: EditModel, copying metadata: any MetadataEditing) {
        convert = { [weak self, weak edit] old, name in
            guard let self, let edit else { return nil }
            return try await converted(old, to: name, edit: edit, metadata: metadata)
        }
    }

    private func converted(_ old: URL, to name: String, edit: EditModel, metadata: any MetadataEditing) async throws -> URL? {
        let new = old.deletingLastPathComponent().appending(component: name)
        guard !name.contains("/"), !name.contains(":"), let format = edit.format(of: new), format != edit.format(of: old),
              !(edit.isEdited && isShown(old)) else { return nil }
        guard await !viewer.lister.exists(new) else { throw MacLensError.nameTaken }
        let kept = try await metadata.info(for: old)
        let saved = try await edit.editor.save(.file(old), edit: PictureEdit(), as: format, quality: EditModel.saveQuality, to: new)
        if saved.backup != nil {
            try await edit.editor.swapBack(saved)
            throw MacLensError.nameTaken
        }
        do {
            try await keep(kept, on: new, with: metadata)
        } catch {
            _ = try? await files.trash(new)
            throw error
        }
        let place = try await swapIn(new, for: old, edit: edit)
        let step = ConvertedFile(here: new, away: old, place: place)
        register(step, title: Self.convertTitle) { $0.flip(step, edit: edit) }
        return new
    }

    private func keep(_ info: PictureInfo, on new: URL, with metadata: any MetadataEditing) async throws {
        if !info.tags.isEmpty { try await metadata.apply(.tags(info.tags), to: new) }
        if let created = info.created { try await metadata.apply(.created(created), to: new) }
    }

    private func swapIn(_ new: URL, for old: URL, edit: EditModel) async throws -> URL {
        edit.noteOwnWrite(new)
        viewer.refresh(renamed: [old: new], modified: [new])
        await viewer.settledRefresh()
        let place: URL
        do {
            place = try await files.trash(old)
        } catch {
            if (try? await files.trash(new)) != nil {
                viewer.refresh(renamed: [new: old])
                await viewer.settledRefresh()
            }
            throw error
        }
        await relist()
        if isShown(new) { viewer.reload(forgetting: [new]) }
        return place
    }

    private func flip(_ step: ConvertedFile, edit: EditModel) {
        let undo = register(step, title: Self.convertTitle) { $0.flip(step, edit: edit) }
        queue { [self] in
            do {
                try await files.move(step.place, to: step.away)
                step.place = try await swapIn(step.away, for: step.here, edit: edit)
                swap(&step.here, &step.away)
            } catch {
                undo?.removeAllActions(withTarget: step)
                await fail(step.here, error)
            }
        }
    }
}
