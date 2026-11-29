import Foundation

nonisolated enum FileActionsOptions {
    static let confirmsTrash = Option<Bool>("confirmsTrash", false)
    static let confirmsDeleteImmediately = Option<Bool>("confirmsDeleteImmediately", true)
    static let deletesWithDeleteKey = Option<Bool>("deletesWithDeleteKey", false)
    static let keepsRecentFiles = Option<Bool>("keepsRecentFiles", false)
}
