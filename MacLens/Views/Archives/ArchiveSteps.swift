import AppKit
import Combine
import Foundation
import MacLensInterface

@MainActor
final class ArchiveSteps: ObservableObject {
    private struct Failed {
        let document: URL
        let archive: URL
        let forward: Bool
    }

    private static let walk = URL(filePath: "/", directoryHint: .isDirectory)

    let model: ViewerModel
    private(set) var stepping: Task<Void, Never>?
    private var failed: Failed?

    init(model: ViewerModel) {
        self.model = model
    }

    func step(forward: Bool) {
        let chord = forward ? #selector(NSResponder.makeBaseWritingDirectionLeftToRight(_:)) : #selector(NSResponder.makeBaseWritingDirectionRightToLeft(_:))
        guard !model.editsText(chord), model.canStepArchive, let document = model.documentURL else { return }
        let start = failed.flatMap { $0.document == document && $0.forward == forward ? $0.archive : nil } ?? document
        stepping?.cancel()
        model.presses += 1
        model.stepping?.cancel()
        let press = model.presses
        let reader = model.reader
        let subfolders = model.includesSubfolders
        let order = model.listOrder(for: Self.walk)
        stepping = Task { [model] in
            let found: URL?
            do {
                found = try await reader.neighbour(of: start, forward: forward, subfolders: subfolders, order: order)
            } catch {
                if press == model.presses { model.fail(.folder, start.deletingLastPathComponent(), error) }
                return
            }
            guard !Task.isCancelled, press == model.presses, let found else { return }
            let opens = model.opened
            model.open(found)
            guard model.opened != opens, let opening = model.opening else { return }
            await opening.value
            guard !Task.isCancelled, !opening.isCancelled else { return }
            failed = model.documentURL == document ? Failed(document: document, archive: found, forward: forward) : nil
        }
    }
}
