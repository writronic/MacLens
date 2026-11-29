import AppKit
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

extension FileActionsModel {
    func importPhoto(from providers: [NSItemProvider]) -> Bool {
        guard let found = providers.lazy.compactMap({ provider in Self.imageType(of: provider).map { (provider, $0) } }).first else { return false }
        imports += 1
        let number = imports
        importing = Task { await bring(found.0, as: found.1, number: number) }
        return true
    }

    nonisolated static func photoName(_ suggested: String?, extension ext: String) -> String {
        var stem = suggested ?? ""
        if stem.lowercased().hasSuffix(".\(ext.lowercased())") { stem.removeLast(ext.count + 1) }
        if stem.isEmpty || stem.contains("/") || stem.contains(":") { stem = String(localized: "Photo", table: "FileActions") }
        return "\(stem).\(ext)"
    }

    private static func imageType(of provider: NSItemProvider) -> UTType? {
        provider.registeredContentTypes(conformingTo: .image).first { $0.preferredFilenameExtension != nil }
    }

    private func bring(_ provider: NSItemProvider, as type: UTType, number: Int) async {
        let loaded: Data? = await withCheckedContinuation { done in
            _ = provider.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) }
        }
        guard let loaded else { return beep() }
        let name = Self.photoName(provider.suggestedName, extension: type.preferredFilenameExtension ?? "")
        let folder = viewer.folder
        queue { [self] in
            do {
                if let folder {
                    let file = try await files.add(loaded, named: name, to: folder)
                    guard number == imports else { return }
                    viewer.open(file)
                } else {
                    let file = try await files.keepUntitled(loaded, named: name)
                    guard number == imports else { return }
                    viewer.openUntitled(file, title: String(localized: "Untitled", table: "FileActions"), onlyCopy: true)
                }
            } catch {
                await fail(folder ?? URL(filePath: name), error)
            }
        }
        await working?.value
    }
}
