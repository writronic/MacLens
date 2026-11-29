import AppKit
import Darwin
import Foundation
import MacLensInterface

extension MacLensError {
    var writeReason: String {
        switch self {
        case .fileLocked: String(localized: "The file is locked.", table: "Inspector")
        case .readOnlyVolume: String(localized: "The disk is read-only.", table: "Inspector")
        case .noPermission: String(localized: "You don’t have permission to change this file.", table: "Inspector")
        case .fileNotFound: String(localized: "The file is no longer there.", table: "Inspector")
        case .diskFull: String(localized: "The disk is full.", table: "Inspector")
        case .fileBusy: String(localized: "Another app is using the file. Try again later.", table: "Inspector")
        case .formatCannotStore: String(localized: "This format can’t store this change.", table: "Inspector")
        default: String(localized: "An unexpected error occurred.", table: "Inspector")
        }
    }
}

extension Error {
    nonisolated var hasNoRoom: Bool {
        (self as NSError).holdsNoRoom(within: 8)
    }
}

private extension NSError {
    nonisolated func holdsNoRoom(within depth: Int) -> Bool {
        let cocoa = domain == NSCocoaErrorDomain && code == CocoaError.fileWriteOutOfSpace.rawValue
        let posix = domain == NSPOSIXErrorDomain && [Int(ENOSPC), Int(EDQUOT)].contains(code)
        if cocoa || posix { return true }
        guard depth > 0 else { return false }
        let one = userInfo[NSUnderlyingErrorKey].map { [$0] } ?? []
        let several = userInfo[NSMultipleUnderlyingErrorsKey] as? [Any] ?? []
        return (one + several).contains { ($0 as? NSError)?.holdsNoRoom(within: depth - 1) == true }
    }
}

extension NSAlert {
    convenience init(writeFailure error: MacLensError, file: URL) {
        self.init()
        alertStyle = .warning
        messageText = String(localized: "Couldn’t save the change to “\(file.lastPathComponent)”.", table: "Inspector")
        informativeText = error.writeReason
        addButton(withTitle: String(localized: "OK", table: "Inspector"))
    }
}
