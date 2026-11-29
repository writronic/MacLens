import Foundation
import MacLensInterface

enum ArchiveAlert {
    static func title(of problem: ViewerModel.Problem) -> String {
        switch problem.error {
        case .damagedArchive: String(localized: "Unable to open damaged archive “\(problem.name)”.", table: "Archives")
        case .emptyArchive: String(localized: "No Images")
        default: String(localized: "MacLens can’t open “\(problem.name)”.")
        }
    }

    static func detail(of problem: ViewerModel.Problem) -> String {
        switch problem.error {
        case .damagedArchive: ""
        case .emptyArchive: String(localized: "“\(problem.name)” has no images MacLens can open.")
        case .unsupportedEncryption: String(localized: "MacLens can open password-protected archives in ZIP format only.", table: "Archives")
        default: problem.error.reason(folder: false)
        }
    }
}
