import AppKit
import Foundation
import UniformTypeIdentifiers

enum SettingsFile {
    enum Refusal: Error { case newer, unreadable }
    enum Problem: Error { case exportFailed, diskFull, newer, unreadable, reopenFailed }

    static let format = 1
    static let maxBytes = 1_000_000

    struct Field {
        let key: String
        let read: (UserDefaults) -> Any
        let parse: (Any) -> Any?

        init(_ option: Option<Bool>) {
            key = option.key
            read = { option.read($0) }
            parse = { SettingsFile.boolean($0).flatMap { option.accepts($0) ? $0 : nil } }
        }

        init(_ option: Option<Double>) {
            key = option.key
            read = { option.read($0) }
            parse = { raw in
                guard let number = raw as? NSNumber, SettingsFile.boolean(number) == nil, option.accepts(number.doubleValue) else { return nil }
                return number.doubleValue
            }
        }

        init(_ option: Option<String>) {
            key = option.key
            read = { option.read($0) }
            parse = { raw in (raw as? String).flatMap { option.accepts($0) ? $0 : nil } }
        }

        init<Value: RawRepresentable & Sendable>(_ option: Option<Value>) where Value.RawValue == String {
            key = option.key
            read = { option.read($0).rawValue }
            parse = { raw in
                guard let value = (raw as? String).flatMap(Value.init(rawValue:)), option.accepts(value) else { return nil }
                return value.rawValue
            }
        }
    }

    static let fields: [Field] = [
        [Field(AppearanceMode.option), Field(AppLanguage.option), Field(SettingsOptions.reopensLastFile)],
        zoomFields,
        viewToolsFields,
        foldersFields,
        keymapFields,
        fileActionsFields,
        galleryFields,
        viewerFields,
        printFields,
        desktopPictureFields,
        batchFields,
        playbackFields,
        windowsFields,
        archivesFields,
        videoFields,
    ].flatMap(\.self)

    static func export(from defaults: UserDefaults) throws -> Data {
        var root: [String: Any] = ["format": format]
        for field in fields { root[field.key] = field.read(defaults) }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    static func exportFile(
        from defaults: UserDefaults, to url: URL, write: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    ) -> Problem? {
        do {
            try write(export(from: defaults), url)
            return nil
        } catch {
            return error.hasNoRoom ? .diskFull : .exportFailed
        }
    }

    static func values(in url: URL) -> Result<[String: Any], Problem> {
        do {
            return .success(try read(url))
        } catch Refusal.newer {
            return .failure(.newer)
        } catch {
            return .failure(.unreadable)
        }
    }

    static func importFile(_ url: URL, into defaults: UserDefaults, reopen: @MainActor () throws -> Void) -> Problem? {
        switch values(in: url) {
        case .failure(let problem):
            return problem
        case .success(let values):
            apply(values, to: defaults)
            return Relaunch.failed(reopen) ? .reopenFailed : nil
        }
    }

    static func read(_ url: URL) throws -> [String: Any] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try parse(try handle.read(upToCount: maxBytes + 1) ?? Data())
    }

    static func parse(_ data: Data) throws -> [String: Any] {
        guard data.count <= maxBytes, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let version = integer(root["format"]) else { throw Refusal.unreadable }
        guard version <= format else { throw Refusal.newer }
        guard version == format else { throw Refusal.unreadable }
        var values: [String: Any] = [:]
        for field in fields {
            guard let raw = root[field.key] else { continue }
            guard let stored = field.parse(raw) else { throw Refusal.unreadable }
            values[field.key] = stored
        }
        return values
    }

    static func apply(_ values: [String: Any], to defaults: UserDefaults) {
        for (key, value) in values { defaults.set(value, forKey: key) }
        if values[AppLanguage.option.key] != nil {
            _ = AppLanguage.pick(AppLanguage.option.read(defaults), in: defaults, launched: .system)
        }
    }

    private static func boolean(_ raw: Any) -> Bool? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func integer(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber, boolean(number) == nil, number.doubleValue == Double(number.intValue) else { return nil }
        return number.intValue
    }
}

struct SettingsFileIO {
    var saveURL: @MainActor () -> URL? = SettingsFileIO.savePanel
    var openURL: @MainActor () -> URL? = SettingsFileIO.openPanel

    @MainActor static func savePanel() -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "MacLens Settings", table: "Settings") + ".json"
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor static func openPanel() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = String(localized: "Import", table: "Settings")
        return panel.runModal() == .OK ? panel.url : nil
    }
}
