import AppIntents
import AppKit
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

private final class ShortcutsFailure {
    var error: (any Error)?
}

nonisolated enum ShortcutsActions {
    static let folderName = "MacLens Shortcuts"
    static let defaultQuality = 0.85

    typealias Opener = @Sendable (URL, URL) async throws -> Void

    static let systemOpener: Opener = { file, application in
        _ = try await NSWorkspace.shared.open([file], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
    }

    @concurrent
    static func open(_ file: IntentFile, application: URL = Bundle.main.bundleURL, using opener: Opener = systemOpener) async throws {
        let staged = try await stage(file)
        do {
            try await opener(staged.url, application)
        } catch {
            throw ShortcutsError.cannotOpen(file.filename)
        }
    }

    @concurrent
    static func rotate(_ file: IntentFile, direction: ShortcutsDirection, editor: any PictureEditing, loader: any ImageLoading) async throws -> IntentFile {
        let name = file.filename
        let (source, staging) = try await stage(file)
        defer { if let staging { try? FileManager.default.removeItem(at: staging) } }
        let type = await contentType(file, source)
        guard type?.conforms(to: .movie) != true else { throw ShortcutsError.cannotEdit(name) }
        var edit = PictureEdit()
        edit.quarterTurns = direction.quarterTurns
        let format = type.flatMap { PictureFormat(rawValue: $0.identifier) }.flatMap { editor.writableFormats().contains($0) ? $0 : nil }
        let folder: URL
        do {
            folder = try newFolder()
            if let format {
                do {
                    let destination = folder.appending(component: source.lastPathComponent, directoryHint: .notDirectory)
                    return output(try await editor.save(.file(source), edit: edit, as: format, quality: defaultQuality, to: destination).url)
                } catch MacLensError.cannotSave {}
            }
        } catch {
            throw ShortcutsError.cannotEdit(name, reason: await cause(of: error))
        }
        let picture: DecodedImage
        do {
            picture = try await loader.load(ImageRequest(url: source))
        } catch {
            throw type?.conforms(to: .image) == true ? ShortcutsError.cannotEdit(name) : ShortcutsError.cannotOpen(name)
        }
        do {
            let destination = folder.appending(
                component: format == nil ? source.deletingPathExtension().lastPathComponent + ".png" : source.lastPathComponent, directoryHint: .notDirectory
            )
            return output(try await editor.save(.image(picture.image), edit: edit, as: format ?? .png, quality: defaultQuality, to: destination).url)
        } catch {
            throw ShortcutsError.cannotEdit(name, reason: await cause(of: error))
        }
    }

    @concurrent
    static func convert(
        _ file: IntentFile, to format: ShortcutsFormat, quality: Int?,
        resizer: any BatchResizing, editor: any PictureEditing, loader: any ImageLoading
    ) async throws -> IntentFile {
        let name = file.filename
        let (source, staging) = try await stage(file)
        defer { if let staging { try? FileManager.default.removeItem(at: staging) } }
        guard await contentType(file, source)?.conforms(to: .movie) != true else { throw ShortcutsError.cannotEdit(name) }
        guard editor.writableFormats().contains(format.picture) else { throw ShortcutsError.cannotWrite(format.name) }
        let folder = try newFolder()
        let level = quality.map { Double(min(max($0, 1), 100)) / 100 }
        let job = BatchJob(
            files: [source], outputFolder: folder, backupFolderName: "MacLens Backup", resize: .original,
            format: format.picture, quality: level, compression: .none, thumbnails: []
        )
        var main: BatchLine?
        for await event in resizer.run(job).events {
            if case .wrote(let line) = event, line.thumbnailSet == nil, main == nil { main = line }
            if case .finished = event { break }
        }
        guard let main else { throw ShortcutsError.cannotOpen(name) }
        guard let failure = main.failure else {
            guard let url = main.output else { throw ShortcutsError.cannotOpen(name) }
            return output(url)
        }
        guard failure == .cannotSave || failure == .diskFull else { throw ShortcutsError.cannotOpen(name, reason: await reason(of: failure)) }
        do {
            let picture = try await loader.load(ImageRequest(url: source)).image
            let ext = UTType(format.picture.rawValue)?.preferredFilenameExtension ?? source.pathExtension
            let destination = folder.appending(component: source.deletingPathExtension().lastPathComponent + "." + ext, directoryHint: .notDirectory)
            return output(try await editor.save(.image(picture), edit: PictureEdit(), as: format.picture, quality: level ?? defaultQuality, to: destination).url)
        } catch {
            throw ShortcutsError.cannotEdit(name, reason: await cause(of: error))
        }
    }

    @MainActor
    static func setDesktop(
        _ file: IntentFile, option: ShortcutsDesktopOption, displays: ShortcutsDisplays,
        picture: DesktopPicture = DesktopPicture(), editor: any PictureEditing, loader: any ImageLoading
    ) async throws {
        let screens = displays == .all ? NSScreen.screens : Array(NSScreen.screens.prefix(1))
        guard !screens.isEmpty, await contentType(file, file.fileURL)?.conforms(to: .movie) != true else { throw ShortcutsError.cannotSetDesktop() }
        let url = try await copy(file, into: picture.folder)
        var picture = picture
        let failure = ShortcutsFailure()
        picture.report = { failure.error = $0 }
        await picture.set(url, edit: PictureEdit(), style: option.style, on: screens, editor: editor, loader: loader)
        if let error = failure.error {
            try? FileManager.default.removeItem(at: url)
            throw ShortcutsError.cannotSetDesktop(reason: await cause(of: error))
        }
    }

    private static func stage(_ file: IntentFile) async throws -> (url: URL, folder: URL?) {
        if let url = file.fileURL { return (url, nil) }
        do {
            let folder = try newFolder()
            let last = file.filename.split(separator: "/").last.map(String.init) ?? ""
            let name = last.isEmpty || last == "." || last == ".." || last.contains(":")
                ? String(localized: "Untitled", table: "FileActions") + (file.type?.preferredFilenameExtension.map { "." + $0 } ?? "") : last
            let url = folder.appending(component: name, directoryHint: .notDirectory)
            try file.data.write(to: url)
            return (url, folder)
        } catch {
            throw ShortcutsError.cannotOpen(file.filename, reason: await cause(of: error))
        }
    }

    @concurrent
    private static func copy(_ file: IntentFile, into folder: URL) async throws -> URL {
        do {
            let name = URL(filePath: file.filename)
            let ext = name.pathExtension.isEmpty ? "" : "." + name.pathExtension
            let url = folder.appending(
                component: "\(name.deletingPathExtension().lastPathComponent) \(UUID().uuidString.prefix(8))\(ext)", directoryHint: .notDirectory
            )
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let source = file.fileURL { try FileManager.default.copyItem(at: source, to: url) } else { try file.data.write(to: url) }
            return url
        } catch {
            throw ShortcutsError.cannotOpen(file.filename, reason: await cause(of: error))
        }
    }

    private static func newFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(component: folderName, directoryHint: .isDirectory)
            .appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @concurrent
    private static func contentType(_ file: IntentFile, _ url: URL?) async -> UTType? {
        file.type ?? url.flatMap { try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType }
    }

    private static func output(_ url: URL) -> IntentFile {
        var file = IntentFile(fileURL: url)
        file.removedOnCompletion = true
        return file
    }

    static func cause(of error: any Error) async -> String? {
        let full = (error as? MacLensError) == .diskFull || error.hasNoRoom
        return full ? await reason(of: .diskFull) : nil
    }

    @MainActor
    private static func reason(of error: MacLensError) -> String {
        error.reason(folder: false)
    }
}
