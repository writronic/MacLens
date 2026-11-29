import AppKit
import Foundation
import MacLensInterface

private extension NSPasteboard.PasteboardType {
    static let icns = NSPasteboard.PasteboardType("com.apple.icns")
}

extension FileActionsModel {
    func paste() {
        guard !asking, !isRepeat() else { return }
        pastes += 1
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        let first = urls?.first
        let paste = pastes
        let isFileIcon = first != nil && pasteboard.types?.contains(.icns) == true
        let picture: PastedSource? = isFileIcon ? nil
            : pasteboard.data(forType: .png).map { .base64($0, name: "Untitled.png") }
            ?? pasteboard.data(forType: .tiff).map { .base64($0, name: "Untitled.tiff") }
        let text = picture == nil ? pasteboard.string(forType: .string) ?? "" : ""
        let lister = viewer.lister
        queue { [self] in
            let opened = viewer.opened
            let source: PastedSource
            if let first, picture == nil {
                source = .file(first)
            } else if let first, await lister.exists(first) {
                source = .file(first)
            } else if let picture {
                source = picture
            } else {
                source = await PastedText.resolve(text) { await lister.exists($0) }
            }
            guard paste == pastes, opened == viewer.opened else { return }
            await show(source, paste: paste, opened: opened)
        }
    }

    func adopt(_ file: URL) {
        pastes += 1
        let paste = pastes
        let opened = viewer.opened
        adopting = Task { [self] in
            do {
                let copy = try await files.keepUntitled(files.contents(of: file), named: file.lastPathComponent)
                guard paste == pastes, opened == viewer.opened else { return }
                viewer.openUntitled(copy, title: String(localized: "Untitled", table: "FileActions"), onlyCopy: true)
            } catch {
                if paste == pastes { await fail(file, error) }
            }
        }
    }

    func open(typed text: String) async -> Bool {
        let source = await PastedText.resolve(text) { _ in false }
        switch source {
        case .web, .base64: break
        case .file, .none: return false
        }
        guard !Task.isCancelled else { return false }
        pastes += 1
        let paste = pastes
        queue { [self] in await show(source, paste: paste, opened: viewer.opened) }
        return true
    }

    private func show(_ source: PastedSource, paste: Int, opened: Int) async {
        switch source {
        case .file(let url):
            viewer.open(url)
            await viewer.opening?.value
        case .base64(let data, let name):
            let title = String(localized: "Untitled", table: "FileActions")
            let file: URL
            do {
                file = try await files.keepUntitled(data, named: name)
            } catch {
                if paste == pastes { await fail(URL(filePath: title), error) }
                return
            }
            guard paste == pastes, opened == viewer.opened else { return }
            viewer.openUntitled(file, title: title)
            await viewer.opening?.value
        case .web(let address):
            open(web: address)
        case .none:
            beep()
        }
    }
}
