import CoreGraphics
import Foundation
import SwiftUI

public enum PictureFormat: String, Sendable, CaseIterable {
    case png = "public.png"
    case jpeg = "public.jpeg"
    case heic = "public.heic"
    case avif = "public.avif"
    case tiff = "public.tiff"
    case gif = "com.compuserve.gif"
    case bmp = "com.microsoft.bmp"
    case webp = "org.webmproject.webp"
    case jpegXL = "public.jpeg-xl"
}

public struct ColorBalance: Sendable, Equatable {
    public var cyanRed = 0.0
    public var magentaGreen = 0.0
    public var yellowBlue = 0.0
    public init() {}
}

public struct Adjustments: Sendable, Equatable {
    public var hue = 0.0
    public var saturation = 0.0
    public var temperature = 0.0
    public var tint = 0.0
    public var vibrance = 0.0
    public var brightness = 0.0
    public var contrast = 0.0
    public var exposure = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var blacks = 0.0
    public var whites = 0.0
    public var gamma = 1.0
    public var dehaze = 0.0
    public var clarity = 0.0
    public var grain = 0.0
    public var sharpen = 0.0
    public var vignette = 0.0
    public var blur = 0.0
    public var sketch = 0.0
    public var posterize = 0.0
    public var solarize = 0.0
    public var shadowBalance = ColorBalance()
    public var midtoneBalance = ColorBalance()
    public var highlightBalance = ColorBalance()
    public var blackAndWhite = false
    public var negative = false
    public var oldMovie = false
    public init() {}
}

public struct PictureEdit: Sendable, Equatable {
    public var crop: CGRect?
    public var size: CGSize?
    public var adjustments = Adjustments()
    public var quarterTurns = 0
    public var flipped = false
    public var reencodes = false
    public var onlyPage: Int?
    public var editedPage: Int?
    public init() {}
}

public enum PictureSource: Sendable {
    case file(URL)
    case image(CGImage)
}

public struct SavedPicture: Sendable, Equatable {
    public let url: URL
    public let backup: URL?
    public init(url: URL, backup: URL?) {
        self.url = url
        self.backup = backup
    }
}

public protocol PictureEditing: Sendable {
    func writableFormats() -> [PictureFormat]
    func render(_ picture: CGImage, sourceSize: CGSize, edit: PictureEdit) async throws -> CGImage
    func save(_ source: PictureSource, edit: PictureEdit, as format: PictureFormat, quality: Double, to destination: URL) async throws -> SavedPicture
    func optimize(_ url: URL) async throws -> SavedPicture?
    func swapBack(_ saved: SavedPicture) async throws
    func discardBackups()
}

public extension EnvironmentValues {
    @Entry var pictureEditor: any PictureEditing = MissingPictureEditor()
}
