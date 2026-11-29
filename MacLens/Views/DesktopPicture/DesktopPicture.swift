import AppKit
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

protocol DesktopWorkspace {
    func setDesktopImageURL(_ url: URL, for screen: NSScreen, options: [NSWorkspace.DesktopImageOptionKey: Any]) throws
    func desktopImageURL(for screen: NSScreen) -> URL?
}

extension NSWorkspace: DesktopWorkspace {}

extension DesktopPictureOptions.Style {
    var workspaceOptions: [NSWorkspace.DesktopImageOptionKey: Any] {
        switch self {
        case .fill, .tile: [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true]
        case .fit: [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: false]
        case .stretch: [.imageScaling: NSImageScaling.scaleAxesIndependently.rawValue]
        case .center: [.imageScaling: NSImageScaling.scaleNone.rawValue]
        }
    }
}

struct DesktopPicture {
    nonisolated static let keptRecent = 10
    nonisolated static let nativeTypes: [UTType] = [.jpeg, .png, .heic, .heif, .tiff]

    var workspace: any DesktopWorkspace = NSWorkspace.shared
    var screens: () -> [NSScreen] = { NSScreen.screens }
    var folder = URL.applicationSupportDirectory
        .appending(component: Bundle.main.bundleIdentifier ?? "com.writronic.maclens", directoryHint: .isDirectory)
        .appending(component: "Desktop Pictures", directoryHint: .isDirectory)
    var report: @MainActor (any Error) -> Void = { _ = DesktopPicture.alert($0).runModal() }

    func set(
        _ url: URL, edit: PictureEdit, style: DesktopPictureOptions.Style, on targets: [NSScreen],
        editor: any PictureEditing, loader: any ImageLoading, temporary: Bool = false, page: Int = 0
    ) async {
        do {
            let file = try await file(for: url, edit: edit, temporary: temporary, page: page, editor: editor, loader: loader)
            var tiles: [String: URL] = [:]
            var placed: [(NSScreen, URL)] = []
            for screen in targets {
                guard style == .tile else {
                    placed.append((screen, file))
                    continue
                }
                let size = Self.pixelSize(of: screen)
                let key = "\(Int(size.width))x\(Int(size.height))"
                if tiles[key] == nil { tiles[key] = try await tile(file, of: url, size: size, editor: editor, loader: loader) }
                placed.append((screen, tiles[key] ?? file))
            }
            guard !Task.isCancelled else { return }
            for (screen, picture) in placed {
                try workspace.setDesktopImageURL(picture, for: screen, options: style.workspaceOptions)
            }
            await Self.prune(folder, keeping: Set(screens().compactMap { workspace.desktopImageURL(for: $0) }))
        } catch {
            if !Task.isCancelled { report(error) }
        }
    }

    static func pixelSize(of screen: NSScreen) -> CGSize {
        CGSize(width: (screen.frame.width * screen.backingScaleFactor).rounded(), height: (screen.frame.height * screen.backingScaleFactor).rounded())
    }

    private func file(
        for url: URL, edit: PictureEdit, temporary: Bool, page: Int, editor: any PictureEditing, loader: any ImageLoading
    ) async throws -> URL {
        if edit == PictureEdit(), !temporary, page == 0, await Self.isNative(url) {
            _ = try await loader.preview(url)
            return url
        }
        let picture = try await loader.load(ImageRequest(url: url, page: page)).image
        return try await write(picture, edit: edit, named: Self.name(of: url), editor: editor)
    }

    private func tile(_ file: URL, of source: URL, size: CGSize, editor: any PictureEditing, loader: any ImageLoading) async throws -> URL {
        let picture = try await loader.load(ImageRequest(url: file)).image
        let tiled = try await TiledPicture.draw(picture, width: Int(size.width), height: Int(size.height))
        return try await write(tiled, edit: PictureEdit(), named: Self.name(of: source) + " \(Int(size.width))x\(Int(size.height))", editor: editor)
    }

    func write(_ picture: CGImage, edit: PictureEdit, named name: String, editor: any PictureEditing) async throws -> URL {
        let destination = try await Self.destination(folder, name: name)
        _ = try await editor.save(.image(picture), edit: edit, as: .png, quality: 1, to: destination)
        return destination
    }

    static func name(of url: URL) -> String {
        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits).\(secondFraction: .fractional(3))",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)
        ))
        return url.deletingPathExtension().lastPathComponent + " " + stamp
    }

    @concurrent nonisolated private static func isNative(_ url: URL) async -> Bool {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        return nativeTypes.contains { type.conforms(to: $0) }
    }

    @concurrent nonisolated private static func destination(_ folder: URL, name: String) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(component: name + ".png", directoryHint: .notDirectory)
    }

    @concurrent nonisolated static func prune(_ folder: URL, keeping shown: Set<URL>) async {
        let manager = FileManager.default
        let kept = Set(shown.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
        guard let files = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let newest = files
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        for (file, _) in newest.dropFirst(keptRecent) where !kept.contains(file.standardizedFileURL.resolvingSymlinksInPath().path) {
            try? manager.removeItem(at: file)
        }
    }

    static func alert(_ error: any Error) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "MacLens can’t set the desktop picture.", table: "DesktopPicture")
        alert.informativeText =
            if let known = error as? MacLensError { known.reason(folder: false) }
            else if error.hasNoRoom { MacLensError.diskFull.reason(folder: false) }
            else if (error as? CocoaError)?.isFileError == true { error.localizedDescription }
            else { MacLensError.cannotSave.reason(folder: false) }
        alert.addButton(withTitle: String(localized: "OK"))
        return alert
    }
}
