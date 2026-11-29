import AppKit
import Foundation
import UniformTypeIdentifiers

struct OpenWith {
    nonisolated struct App: Sendable, Equatable, Identifiable {
        let url: URL
        let name: String
        let isDefault: Bool

        var id: String { url.standardizedFileURL.path }

        var title: String { isDefault ? String(localized: "\(name) (default)", table: "FileActions") : name }
    }

    var lookUp: (URL) async -> [App]
    var open: (URL, URL) async -> Bool
    var chooseApp: () -> URL?
    var reveal: ([URL]) -> Void
    var beep: () -> Void

    static var live: OpenWith {
        OpenWith(
            lookUp: { await find($0) },
            open: { file, app in
                do {
                    _ = try await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                    return true
                } catch {
                    return false
                }
            },
            chooseApp: { chooseFromApplications() },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting($0) },
            beep: { NSSound.beep() }
        )
    }

    nonisolated static func rows(
        preferred: URL?, all: [URL], own: String?, identify: (URL) -> String?, name: (URL) -> String
    ) -> [App] {
        var seen: Set<String> = []
        var found: [App] = []
        for (position, url) in ([preferred].compactMap(\.self) + all).enumerated() {
            guard seen.insert(url.standardizedFileURL.path).inserted, own == nil || identify(url) != own else { continue }
            found.append(App(url: url, name: name(url), isDefault: preferred != nil && position == 0))
        }
        let first = found.first?.isDefault == true ? [found.removeFirst()] : []
        return first + found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @concurrent nonisolated static func find(_ file: URL) async -> [App] {
        let workspace = NSWorkspace.shared
        return rows(
            preferred: workspace.urlForApplication(toOpen: file), all: workspace.urlsForApplications(toOpen: file),
            own: Bundle.main.bundleIdentifier, identify: { Bundle(url: $0)?.bundleIdentifier }, name: displayName
        )
    }

    nonisolated static func displayName(_ app: URL) -> String {
        let name = FileManager.default.displayName(atPath: app.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private static func chooseFromApplications() -> URL? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

final class OpenWithIcons {
    static let shared = OpenWithIcons()
    static let side: CGFloat = 16

    private let fetch: (URL) -> NSImage
    private var cache: [String: NSImage] = [:]

    init(fetch: @escaping (URL) -> NSImage = { NSWorkspace.shared.icon(forFile: $0.path) }) {
        self.fetch = fetch
    }

    func image(for app: OpenWith.App) -> NSImage {
        if let hit = cache[app.id] { return hit }
        let image = fetch(app.url)
        image.size = NSSize(width: Self.side, height: Self.side)
        cache[app.id] = image
        return image
    }
}
