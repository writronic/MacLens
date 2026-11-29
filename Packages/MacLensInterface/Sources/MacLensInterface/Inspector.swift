import CoreGraphics
import Foundation
import SwiftUI

public enum MetadataText: String, Sendable, CaseIterable {
    case title, subject, authors, copyright, software, comment
}

public enum CameraField: String, Sendable, CaseIterable {
    case make, model, lensMake, lensModel, exposureTime, fNumber, maxAperture, exposureBias, exposureProgram,
         isoSpeed, focalLength, focalLength35mm, digitalZoom, meteringMode, flash, flashEnergy, lightSource,
         whiteBalance, contrast, saturation, sharpness, brightness, colorSpace, compression, compressedBitsPerPixel,
         photometricInterpretation, resolutionUnit, exifVersion
}

public enum MetadataValue: Sendable, Equatable {
    case text(String)
    case number(Double)
    case code(Int)
}

public struct PictureLocation: Sendable, Equatable {
    public let latitude: Double
    public let longitude: Double
    public let altitude: Double?

    public init(latitude: Double, longitude: Double, altitude: Double?) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }
}

public struct FinderTag: Sendable, Equatable {
    public let name: String
    public let color: Int

    public init(name: String, color: Int) {
        self.name = name
        self.color = color
    }
}

public struct MetadataWrites: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let xmp = MetadataWrites(rawValue: 1 << 0)
    public static let exif = MetadataWrites(rawValue: 1 << 1)
    public static let removeAll = MetadataWrites(rawValue: 1 << 2)
    public static let removeLocation = MetadataWrites(rawValue: 1 << 3)
}

public struct PictureInfo: Sendable, Equatable {
    public var typeIdentifier: String
    public var fileSize: Int64
    public var created: Date?
    public var modified: Date?
    public var accessed: Date?
    public var pixelSize: CGSize
    public var dpi: CGSize?
    public var colorModel: String?
    public var profileName: String?
    public var bitDepth: Int?
    public var rating: Int
    public var text: [MetadataText: String]
    public var dateTaken: DateComponents?
    public var camera: [CameraField: MetadataValue]
    public var location: PictureLocation?
    public var tags: [FinderTag]
    public var writes: MetadataWrites

    public init(
        typeIdentifier: String, fileSize: Int64, created: Date?, modified: Date?, accessed: Date?, pixelSize: CGSize, dpi: CGSize?,
        colorModel: String?, profileName: String?, bitDepth: Int?, rating: Int, text: [MetadataText: String],
        dateTaken: DateComponents?, camera: [CameraField: MetadataValue], location: PictureLocation?,
        tags: [FinderTag], writes: MetadataWrites
    ) {
        self.typeIdentifier = typeIdentifier
        self.fileSize = fileSize
        self.created = created
        self.modified = modified
        self.accessed = accessed
        self.pixelSize = pixelSize
        self.dpi = dpi
        self.colorModel = colorModel
        self.profileName = profileName
        self.bitDepth = bitDepth
        self.rating = rating
        self.text = text
        self.dateTaken = dateTaken
        self.camera = camera
        self.location = location
        self.tags = tags
        self.writes = writes
    }
}

public enum MetadataChange: Sendable, Equatable {
    case rating(Int)
    case text(MetadataText, String)
    case dateTaken(DateComponents?)
    case camera(CameraField, MetadataValue?)
    case removeLocation
    case removeAll
    case created(Date)
    case modified(Date)
    case accessed(Date)
    case tags([FinderTag])
}

public protocol MetadataEditing: Sendable {
    func info(for url: URL) async throws -> PictureInfo
    func apply(_ change: MetadataChange, to url: URL) async throws
}

public extension EnvironmentValues {
    @Entry var metadataEditor: any MetadataEditing = MissingMetadataEditor()
}
