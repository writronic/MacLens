import AppKit
import Combine
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

struct DefaultViewerSystem {
    var types: [UTType]
    var archives: [UTType]
    var current: @MainActor (UTType) -> URL?
    var set: @MainActor (URL, UTType) async throws -> Void
    var app: @MainActor (String) -> URL?
    var icon: @MainActor (URL) -> NSImage = { NSWorkspace.shared.icon(forFile: $0.path) }

    static let empty = DefaultViewerSystem(types: [], archives: [], current: { _ in nil }, set: { _, _ in }, app: { _ in nil })
}

final class DefaultViewerModel: ObservableObject {
    enum Group: CaseIterable, Hashable {
        case common, raw, other, archives
    }

    enum Opens: Equatable {
        case none
        case app(URL)
        case several
    }

    struct Row: Identifiable, Equatable {
        let group: Group
        let opens: Opens
        let isOn: Bool

        var id: Group { group }
    }

    static let previousKey = "defaultViewerPrevious"
    static let previewID = "com.apple.Preview"
    static let archiveUtilityID = "com.apple.archiveutility"
    static let commonTypes: Set<UTType> = [.jpeg, .png, .heic, .heif, .gif, .webP, .tiff, .bmp]

    let types: [Group: [UTType]]
    @Published private(set) var rows: [Row] = []
    @Published private(set) var failures: [Group: String] = [:]
    @Published private(set) var isWorking = false
    private let system: DefaultViewerSystem
    private let defaults: UserDefaults
    private let own: URL
    private let ownIdentity: String?
    private var icons: [URL: NSImage] = [:]

    init(system: DefaultViewerSystem, defaults: UserDefaults, own: URL = Bundle.main.bundleURL) {
        self.system = system
        self.defaults = defaults
        self.own = own
        ownIdentity = Self.identity(own)
        let all = Set(system.types.filter(Self.isSettable))
        let common = all.intersection(Self.commonTypes)
        let raw = all.subtracting(common).filter { $0.conforms(to: .rawImage) }
        let other = all.subtracting(common).subtracting(raw)
        types = [
            .common: Self.sorted(common),
            .raw: Self.sorted(raw),
            .other: Self.sorted(other),
            .archives: Self.sorted(Set(system.archives.filter(Self.isSettable))),
        ]
    }

    private static func fallbackID(for group: Group) -> String {
        group == .archives ? archiveUtilityID : previewID
    }

    static func name(of app: URL) -> String {
        let shown = FileManager.default.displayName(atPath: app.path)
        return shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
    }

    func icon(of app: URL) -> NSImage {
        if let hit = icons[app] { return hit }
        let image = system.icon(app)
        icons[app] = image
        return image
    }

    func refresh() {
        rows = Group.allCases.compactMap { group in
            let list = types[group] ?? []
            guard !list.isEmpty else { return nil }
            let opens = opens(list)
            if case .app(let url) = opens, isOwn(url) { return Row(group: group, opens: opens, isOn: true) }
            return Row(group: group, opens: opens, isOn: false)
        }
    }

    func turn(_ group: Group, on: Bool) async {
        guard !isWorking else { return }
        isWorking = true
        failures[group] = nil
        var previous = defaults.dictionary(forKey: Self.previousKey) as? [String: String] ?? [:]
        do {
            for type in types[group] ?? [] {
                let now = system.current(type)
                if on {
                    if isOwn(now) { continue }
                    try await choose(own, for: type)
                    guard isOwn(system.current(type)) else { break }
                    if let now { previous[type.identifier] = Bundle(url: now)?.bundleIdentifier }
                } else {
                    if isOwn(now) {
                        let fallback = Self.fallbackID(for: group)
                        let stored = previous[type.identifier] ?? fallback
                        guard let url = system.app(stored) ?? system.app(fallback) else { throw MacLensError.fileNotFound }
                        try await choose(url, for: type)
                        guard !isOwn(system.current(type)) else { break }
                    }
                    previous[type.identifier] = nil
                }
                defaults.set(previous, forKey: Self.previousKey)
            }
        } catch {
            let known = error as? MacLensError ?? (error.hasNoRoom ? .diskFull : .cannotChangeFile)
            failures[group] = String(localized: "MacLens could not change the default app: \(known.reason(folder: false))", table: "Settings")
        }
        isWorking = false
        refresh()
    }

    private func choose(_ app: URL, for type: UTType) async throws {
        do {
            try await system.set(app, type)
        } catch let error as CocoaError where error.code == .fileReadUnknown {}
    }

    private func opens(_ list: [UTType]) -> Opens {
        let apps = list.map { system.current($0) }
        guard let first = apps.first else { return .none }
        guard apps.allSatisfy({ Self.identity($0) == Self.identity(first) }) else { return .several }
        return first.map(Opens.app) ?? .none
    }

    private func isOwn(_ app: URL?) -> Bool {
        Self.identity(app) == ownIdentity
    }

    private static func identity(_ app: URL?) -> String? {
        guard let app else { return nil }
        return Bundle(url: app)?.bundleIdentifier ?? app.standardizedFileURL.path
    }

    private static func isSettable(_ type: UTType) -> Bool {
        guard !type.isDynamic else { return false }
        let extensions = type.tags[.filenameExtension] ?? []
        return extensions.isEmpty || extensions.contains { UTType(filenameExtension: $0) == type }
    }

    private static func sorted(_ set: Set<UTType>) -> [UTType] {
        set.sorted { $0.identifier < $1.identifier }
    }
}
