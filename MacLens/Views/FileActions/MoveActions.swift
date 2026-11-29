import AppKit
import Foundation
import MacLensInterface

extension FileActionsModel {
    static var moveTitle: String { String(localized: "Move", table: "FileActions") }

    static var addTitle: String { String(localized: "Add", table: "FileActions") }

    static func folderPanel(startingIn start: URL, prompt: String) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = start
        panel.prompt = prompt
        return panel
    }

    static func panel(startingIn start: URL, prompt: String, on window: NSWindow?) async -> URL? {
        let panel = folderPanel(startingIn: start, prompt: prompt)
        guard let window else { return panel.runModal() == .OK ? panel.url : nil }
        return await withCheckedContinuation { done in
            panel.beginSheetModal(for: window) { done.resume(returning: $0 == .OK ? panel.url : nil) }
        }
    }

    func moveTo(_ file: URL) async {
        guard !viewer.inArchive, !asking, !isRepeat() else { return }
        guard !asksToLeave(file, { Task { await self.moveTo(file) } }), changing.insert(file).inserted else { return }
        queue { [self] in
            defer { changing.remove(file) }
            guard await landed(file) != nil else { return }
            guard let folder = await folder(startingIn: file.deletingLastPathComponent()) else { return }
            let destination = folder.appending(component: file.lastPathComponent)
            guard destination.standardizedFileURL.path != file.standardizedFileURL.path else { return }
            let step = FileStep(file, to: destination, shows: isShown(file))
            guard await moved(step) else { return }
            register(step, title: Self.moveTitle) { $0.moveBack(step) }
        }
        await working?.value
    }

    private func moved(_ step: FileStep) async -> Bool {
        do {
            try await files.move(step.from, to: step.to)
        } catch MacLensError.nameTaken {
            let alert = NSAlert()
            alert.messageText = String(localized: "An item named “\(step.from.lastPathComponent)” already exists in this location.", table: "FileActions")
            alert.addButton(withTitle: String(localized: "OK"))
            _ = await question(alert)
            return false
        } catch {
            await fail(step.from, error)
            return false
        }
        recents.rename([step.from: step.to])
        viewer.expectMove(step.from, to: step.to)
        await relist()
        return true
    }

    private func moveBack(_ step: FileStep) {
        let again = FileStep(step.from, to: step.to)
        let undo = register(again, title: Self.moveTitle) { $0.moveAgain(again) }
        queue { [self] in
            do {
                try await files.move(step.to, to: step.from)
            } catch {
                undo?.removeAllActions(withTarget: again)
                return await fail(step.from, error)
            }
            recents.rename([step.to: step.from])
            viewer.expectMove(step.to, to: step.from)
            if step.shows {
                viewer.adopt(step.from)
                await viewer.opening?.value
            } else {
                await relist()
            }
        }
    }

    private func moveAgain(_ step: FileStep) {
        let undo = register(step, title: Self.moveTitle) { $0.moveBack(step) }
        queue { [self] in
            step.shows = isShown(step.from)
            if await !moved(step) { undo?.removeAllActions(withTarget: step) }
        }
    }
}
