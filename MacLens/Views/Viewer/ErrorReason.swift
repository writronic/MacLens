import Foundation
import MacLensInterface

extension MacLensError {
    func reason(folder: Bool) -> String {
        switch self {
        case .cannotOpen, .cannotWatchFolder, .nameTaken, .nameInvalid, .cannotTrash,
             .cannotReadInfo, .formatCannotStore, .fileLocked, .readOnlyVolume, .fileBusy, .cannotPlay,
             .damagedArchive, .emptyArchive, .passwordRequired, .wrongPassword, .unsupportedEncryption:
            String(localized: "It may be damaged or use a file format that MacLens doesn’t recognize.")
        case .cannotSave, .cannotEdit, .cannotChangeFile: writeReason
        case .diskFull: String(localized: "The disk is full.", table: "Inspector")
        case .cannotListFolder: String(localized: "MacLens can’t read the folder’s contents.")
        case .fileNotFound: folder ? String(localized: "The folder may have been moved or deleted.") : String(localized: "The file may have been moved or deleted.")
        case .emptyFile: String(localized: "The file is empty.")
        case .noPermission: String(localized: "You don’t have permission to view it.")
        case .unsupportedFormat: String(localized: "It uses a file format that MacLens doesn’t recognize.")
        case .damaged: String(localized: "The file is damaged.")
        case .tooLarge: String(localized: "The image is too large to open.")
        case .addressNotFound: String(localized: "The file may have been moved or deleted.")
        case .cannotDownload: String(localized: "The connection may have failed, or the server didn’t send the file.")
        }
    }
}
