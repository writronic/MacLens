import AppKit
import Foundation
import MacLensInterface

final class FileStep {
    let from: URL
    var to: URL
    var shows: Bool

    init(_ from: URL, to: URL, shows: Bool = false) {
        self.from = from
        self.to = to
        self.shows = shows
    }
}

extension FileActionsModel {
    private static var duplicateTitle: String { String(localized: "Duplicate", table: "FileActions") }

    func duplicate(_ file: URL) async {
        guard !viewer.inArchive, !asking, !isRepeat(), changing.insert(file).inserted else { return }
        queue { [self] in
            defer { changing.remove(file) }
            let shows = isShown(file)
            let copy: URL
            do {
                copy = try await files.duplicate(file)
            } catch {
                return await fail(file, error)
            }
            let step = FileStep(file, to: copy)
            register(step, title: Self.duplicateTitle) { $0.removeCopy(step) }
            await show(copy, instead: shows)
        }
        await working?.value
    }

    private func removeCopy(_ step: FileStep) {
        let again = FileStep(step.from, to: step.to)
        let undo = register(again, title: Self.duplicateTitle) { $0.duplicateAgain(again) }
        queue { [self] in
            let shows = isShown(step.from) || isShown(step.to)
            do {
                _ = try await files.trash(step.to)
            } catch {
                undo?.removeAllActions(withTarget: again)
                return await fail(step.to)
            }
            await show(step.from, instead: shows)
        }
    }

    private func duplicateAgain(_ step: FileStep) {
        let undo = register(step, title: Self.duplicateTitle) { $0.removeCopy(step) }
        queue { [self] in
            let shows = isShown(step.from) || isShown(step.to)
            do {
                step.to = try await files.duplicate(step.from)
            } catch {
                undo?.removeAllActions(withTarget: step)
                return await fail(step.from, error)
            }
            await show(step.to, instead: shows)
        }
    }

    private func show(_ file: URL, instead shows: Bool) async {
        if shows {
            viewer.adopt(file)
            await viewer.opening?.value
        } else {
            await relist()
        }
    }
}
