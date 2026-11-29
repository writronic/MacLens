import CoreGraphics
import Foundation
import SwiftUI

public struct FileFacts: Sendable, Equatable {
    public let pixelSize: CGSize?
    public let byteCount: Int64
    public let modified: Date
    public let tagColors: [Int]

    public init(pixelSize: CGSize?, byteCount: Int64, modified: Date, tagColors: [Int]) {
        self.pixelSize = pixelSize
        self.byteCount = byteCount
        self.modified = modified
        self.tagColors = tagColors
    }
}

public protocol ThumbnailLoading: Sendable {
    func facts(of url: URL) async throws -> FileFacts
    func thumbnail(of url: URL, fitting box: CGSize, filling: Bool) async throws -> CGImage
}

public extension EnvironmentValues {
    @Entry var thumbnailLoader: any ThumbnailLoading = MissingThumbnailLoader()
}
