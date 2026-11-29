import CoreGraphics
import Foundation
import SwiftUI

public enum ImageDynamicRange: Sendable, Hashable {
    case standard
    case high
}

public struct ImageRequest: Sendable, Hashable {
    public let url: URL
    public let page: Int
    public let fitting: CGSize?
    public let colorSpace: CGColorSpace?
    public let dynamicRange: ImageDynamicRange

    public init(url: URL, page: Int = 0, fitting: CGSize? = nil, colorSpace: CGColorSpace? = nil, dynamicRange: ImageDynamicRange = .standard) {
        self.url = url
        self.page = page
        self.fitting = fitting
        self.colorSpace = colorSpace
        self.dynamicRange = dynamicRange
    }
}

public struct ImagePreview: Sendable {
    public let pixelSize: CGSize
    public let pixelsPerPoint: CGFloat
    public let pageCount: Int
    public let thumbnail: CGImage?

    public init(pixelSize: CGSize, pixelsPerPoint: CGFloat = 1, pageCount: Int, thumbnail: CGImage?) {
        self.pixelSize = pixelSize
        self.pixelsPerPoint = pixelsPerPoint
        self.pageCount = pageCount
        self.thumbnail = thumbnail
    }
}

public struct DecodedImage: Sendable {
    public let image: CGImage
    public let pixelSize: CGSize
    public let pixelsPerPoint: CGFloat
    public let isComplete: Bool
    public let isVector: Bool

    public init(image: CGImage, pixelSize: CGSize, pixelsPerPoint: CGFloat = 1, isComplete: Bool = true, isVector: Bool = false) {
        self.image = image
        self.pixelSize = pixelSize
        self.pixelsPerPoint = pixelsPerPoint
        self.isComplete = isComplete
        self.isVector = isVector
    }

    public var pointSize: CGSize {
        CGSize(width: pixelSize.width / pixelsPerPoint, height: pixelSize.height / pixelsPerPoint)
    }
}

public protocol ImageLoading: Sendable {
    func preview(_ url: URL) async throws -> ImagePreview
    func load(_ request: ImageRequest) async throws -> DecodedImage
}

public protocol ImageCaching: ImageLoading {
    func keptImage(for request: ImageRequest) -> DecodedImage?
    func keep(_ requests: [ImageRequest], for viewer: ViewerID) async
    func forget(_ urls: Set<URL>) async
    func release(_ viewer: ViewerID) async
}

public extension EnvironmentValues {
    @Entry var imageCache: any ImageCaching = MissingImageCache()
}
