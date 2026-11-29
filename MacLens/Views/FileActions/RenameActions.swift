import AppKit
import Foundation
import MacLensInterface

private final class RenameField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { currentEditor()?.selectedRange = RenameName.baseRange(of: stringValue) }
        return became
    }
}

final class RenamedFile {
    var file: URL
    let name: String

    init(_ file: URL, name: String) {
        self.file = file
        self.name = name
    }
}

extension FileActionsModel {
    private enum Renaming { case renamed, refused, ended }

    private static var renameTitle: String { String(localized: "Rename", table: "FileActions") }
    private static var cancelTitle: String { String(localized: "Cancel", table: "FileActions") }

    func rename(_ url: URL) async {
        guard !viewer.inArchive, !asking, !renaming else { return }
        renaming = true
        queue { [self] in
            defer { renaming = false }
            guard await landed(url) != nil else { return }
            var typed = url.lastPathComponent
            while let name = await askName(for: url, typed: typed) {
                typed = name
                guard await applied(url, name) == .refused else { return }
            }
        }
        await working?.value
    }

    func rename(_ url: URL, to name: String) async -> Bool {
        guard !viewer.inArchive, !asking, !renaming else { return false }
        return await withCheckedContinuation { done in
            queue { [self] in done.resume(returning: await applied(url, name) == .renamed) }
        }
    }

    private func askName(for url: URL, typed: String) async -> String? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Rename “\(url.lastPathComponent)”", table: "FileActions")
        alert.addButton(withTitle: Self.renameTitle)
        alert.addButton(withTitle: Self.cancelTitle).keyEquivalent = "\u{1B}"
        let field = RenameField(string: typed)
        field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        field.setAccessibilityLabel(Self.renameTitle)
        alert.accessoryView = field
        alert.layout()
        alert.window.initialFirstResponder = field
        alert.window.makeFirstResponder(field)
        guard await question(alert) == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    private func applied(_ url: URL, _ typed: String) async -> Renaming {
        let old = url.lastPathComponent
        var name = typed
        if RenameName.addsLeadingDot(typed, to: old), await !usesLeadingDot() { return .ended }
        var usesNewExtension = false
        if let change = RenameName.changedExtension(from: old, to: typed) {
            if await keepsExtension(change) {
                name = RenameName.keepingExtension(of: old, in: typed)
            } else {
                usesNewExtension = true
            }
        }
        guard name != old else { return .ended }
        do {
            if usesNewExtension, try await convert?(url, name) != nil { return .renamed }
            let new = try await files.rename(url, to: name)
            viewer.refresh(renamedHere: [url: new])
            await viewer.settledRefresh()
            let back = RenamedFile(new, name: old)
            register(back, title: Self.renameTitle) { $0.flip(back) }
            return .renamed
        } catch MacLensError.nameTaken {
            await refuse(String(localized: "The name “\(name)” is already taken. Please choose a different name.", table: "FileActions"))
        } catch MacLensError.nameInvalid {
            await refuse(String(localized: "The name “\(name)” can’t be used.", table: "FileActions"))
        } catch {
            await fail(url, error)
            return .ended
        }
        return .refused
    }

    private func flip(_ step: RenamedFile) {
        let from = step.file
        let again = RenamedFile(from.deletingLastPathComponent().appending(component: step.name), name: from.lastPathComponent)
        let undo = register(again, title: Self.renameTitle) { $0.flip(again) }
        queue { [self] in
            do {
                let new = try await files.rename(from, to: step.name)
                again.file = new
                viewer.refresh(renamedHere: [from: new])
                await viewer.settledRefresh()
            } catch {
                undo?.removeAllActions(withTarget: again)
                await fail(from)
            }
        }
    }

    private func usesLeadingDot() async -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Are you sure you want to use a name that begins with a dot “.”?", table: "FileActions")
        alert.informativeText = String(localized: "Finder hides files that begin with a period.", table: "FileActions")
        alert.addButton(withTitle: String(localized: "Use “.”", table: "FileActions"))
        alert.addButton(withTitle: Self.cancelTitle).keyEquivalent = "\u{1B}"
        return await question(alert) == .alertFirstButtonReturn
    }

    private func keepsExtension(_ change: (old: String, new: String)) async -> Bool {
        let alert = NSAlert()
        let format = String(localized: "Are you sure you want to change the extension from “%1$@” to “%2$@”?", table: "FileActions")
        alert.messageText = String(format: format, change.old, change.new)
        alert.addButton(withTitle: String(localized: "Use \(change.new)", table: "FileActions"))
        alert.addButton(withTitle: String(localized: "Keep \(change.old)", table: "FileActions"))
        return await question(alert) != .alertFirstButtonReturn
    }

    private func refuse(_ title: String) async {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: String(localized: "OK"))
        _ = await question(alert)
    }
}
