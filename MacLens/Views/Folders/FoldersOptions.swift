import Foundation
import MacLensInterface

nonisolated enum FoldersOptions {
    nonisolated enum AfterDelete: String, Sendable {
        case previous, next
    }

    static let afterDelete = Option<AfterDelete>("afterDelete", .next)
    static let showsWholeFolder = Option<Bool>("showsWholeFolder", true)
    static let includesSubfolders = Option<Bool>("includesSubfolders", false)
    static let sortKey = Option<SortKey>("sortKey", .name)
    static let sortAscending = Option<Bool>("sortAscending", true)
    static let lastRoot = Option<String>("lastRoot", "")
}

extension SettingsFile {
    static let foldersFields: [Field] = [
        Field(FoldersOptions.showsWholeFolder),
        Field(FoldersOptions.afterDelete),
        Field(FoldersOptions.includesSubfolders),
        Field(FoldersOptions.sortKey),
        Field(FoldersOptions.sortAscending),
    ]
}
