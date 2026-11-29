import Foundation

extension ViewerModel {
    var hasVideo: Bool {
        if case .video = content { return true }
        return false
    }

    func showVideo(_ url: URL) {
        if case .video(url) = content { return }
        content = .video(url)
    }
}
