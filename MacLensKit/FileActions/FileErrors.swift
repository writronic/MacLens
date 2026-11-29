import Foundation
import MacLensInterface

extension MacLensError {
    init(changing error: any Error) {
        switch (error as? CocoaError)?.code {
        case .fileWriteFileExists: self = .nameTaken
        case .fileWriteInvalidFileName: self = .nameInvalid
        case .fileWriteNoPermission: self = .noPermission
        case .fileWriteOutOfSpace: self = .diskFull
        default: self = MacLensError(mapping: error, otherwise: .cannotChangeFile)
        }
    }

    init(trashing error: any Error) {
        let mapped = MacLensError(changing: error)
        self = [.fileNotFound, .noPermission].contains(mapped) ? mapped : .cannotTrash
    }

    init(downloading error: any Error) {
        self = MacLensError(writing: error) == .diskFull ? .diskFull : .cannotDownload
    }

    init(downloadStatus status: Int) {
        self = status == 404 ? .addressNotFound : .cannotDownload
    }
}
