import Foundation
import MacLensInterface

extension FileActionsModel {
    func open(web address: URL) {
        viewer.startDownload(downloader.download(address), name: Self.downloadName(of: address))
    }

    func stopDownload() { viewer.stopDownload() }

    static func downloadName(of address: URL) -> String {
        let last = address.lastPathComponent
        return last.isEmpty || last == "/" ? address.host() ?? address.absoluteString : last
    }
}

extension ViewerModel.Problem {
    var downloadTitle: String {
        error == .addressNotFound
            ? String(localized: "The server can’t find “\(name)”.", table: "FileActions")
            : String(localized: "MacLens can’t download “\(name)”.", table: "FileActions")
    }
}
