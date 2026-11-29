import SwiftUI

struct NavigationPane: View {
    let defaults: UserDefaults
    let editor: ShortcutsEditor

    static let sections: [OptionSection] = [
        OptionSection(rows: [
            .toggle(item: .showsWholeFolder, FoldersOptions.showsWholeFolder, Text("Show all images in the folder", tableName: "Settings")),
            .toggle(item: .includesSubfolders, FoldersOptions.includesSubfolders, Text("Include subfolders", tableName: "Settings")),
            .toggle(item: .sortsArchivePagesByFolder, ArchivesOptions.sortsArchivePagesByFolder, Text("Sort archive pages by folder", tableName: "Settings")),
            .slider(item: .stepSpeed, ViewerOptions.stepInterval, Text("Step speed when a key is held", tableName: "Settings"), in: 0.05...0.95, step: 0.01, format: SliderFormat.seconds),
            .toggle(item: .quickPreviews, ViewerOptions.showsQuickPreviews, Text("Show quick previews while a key is held", tableName: "Settings")),
            .toggle(item: .clickSides, ViewToolsOptions.clicksStepPictures, Text("Click the left or right side to change images", tableName: "Settings")),
        ]),
        OptionSection(rows: [
            .slider(item: .preloadCount, ViewerOptions.preloadCount, Text("Images kept ready", tableName: "Settings"), in: 0...30, step: 1, format: Self.preloadValue),
            .choice(item: .cacheMemory, ViewerOptions.cacheMemory, Text("Memory", tableName: "Settings"), memoryItems),
            .choice(item: .biggestFile, ViewerOptions.biggestFile, Text("Biggest file", tableName: "Settings"), fileItems),
            .choice(item: .biggestSize, ViewerOptions.biggestSize, Text("Biggest size in pixels", tableName: "Settings"), sizeItems),
        ]),
    ]

    private static let noLimit = Text("No Limit", tableName: "Settings")

    private static let memoryItems: [(ViewerOptions.Memory, Text)] = ViewerOptions.Memory.allCases.map { item in
        (item, item.bytes.map { Text(Int64($0), format: .byteCount(style: .memory)) } ?? Text("Automatic", tableName: "Settings"))
    }

    private static let fileItems: [(ViewerOptions.FileLimit, Text)] = ViewerOptions.FileLimit.allCases.map { item in
        (item, item.bytes.map { Text(Int64($0), format: .byteCount(style: .file)) } ?? noLimit)
    }

    private static let sizeItems: [(ViewerOptions.SizeLimit, Text)] = ViewerOptions.SizeLimit.allCases.map { item in
        (item, item.pixels.map { Text($0, format: .number) } ?? noLimit)
    }

    nonisolated static func preloadValue(_ count: Double) -> String {
        count == 0 ? String(localized: "Off", table: "Settings") : SliderFormat.whole(count)
    }

    var body: some View {
        let rows = Self.sections[0].rows
        Form {
            Section {
                ForEach(rows.dropLast()) { OptionRowView(row: $0, defaults: defaults) }
                WheelActionRow(editor: editor).settingsAnchor(.scrollWheel)
                ForEach(rows.suffix(1)) { OptionRowView(row: $0, defaults: defaults) }
            }
            Section {
                ForEach(Self.sections[1].rows) { OptionRowView(row: $0, defaults: defaults) }
            } header: {
                Text("Preloading", tableName: "Settings")
            }
        }
        .formStyle(.grouped)
    }
}
