import CoreGraphics
import Foundation
import MacLensInterface

nonisolated struct PreviewMetadataEditor: MetadataEditing {
    func info(for url: URL) async throws -> PictureInfo {
        PictureInfo(
            typeIdentifier: "public.jpeg", fileSize: 2_400_000, created: Date(timeIntervalSince1970: 1_762_128_000),
            modified: Date(timeIntervalSince1970: 1_762_128_000), accessed: Date(timeIntervalSince1970: 1_762_131_600),
            pixelSize: CGSize(width: 1500, height: 1000), dpi: CGSize(width: 72, height: 72), colorModel: "RGB",
            profileName: "Display P3", bitDepth: 8, rating: 4, text: [.title: "Harbour at dusk", .authors: "Writronic"],
            dateTaken: DateComponents(year: 2025, month: 11, day: 3, hour: 18, minute: 42, second: 10),
            camera: [.make: .text("Apple"), .model: .text("iPhone 16 Pro"), .fNumber: .number(1.78), .exposureTime: .number(0.008), .isoSpeed: .number(80), .flash: .code(16)],
            location: PictureLocation(latitude: 41.0082, longitude: 28.9784, altitude: 39), tags: [FinderTag(name: "Blue", color: 4)], writes: []
        )
    }

    func apply(_ change: MetadataChange, to url: URL) async throws {}
}
