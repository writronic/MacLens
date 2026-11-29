import Foundation
import ImageIO

struct KeptMetadata {
    let properties: [CFString: Any]
    let metadata: CGImageMetadata?

    static func read(_ url: URL) async -> KeptMetadata? {
        if url.pathExtension.lowercased() == "livp" {
            return (try? await LivePhotoPackage.stillData(of: url)).flatMap(embedded)
        }
        switch ImageLoader.ownFormat(url) {
        case .raw:
            guard let properties = try? ExifBytes.capture(at: url) else { return nil }
            return KeptMetadata(properties: properties, metadata: nil)
        case .x3f:
            return (try? RawPreview.x3fJPEG(at: url)).flatMap(embedded)
        case .jxl:
            guard let boxes = try? JXLPicture.metadata(at: url) else { return nil }
            return KeptMetadata(
                properties: boxes.exif.flatMap { try? ExifBytes.capture(in: $0) } ?? [:],
                metadata: boxes.xmp.flatMap { CGImageMetadataCreateFromXMPData($0 as CFData) }
            )
        default:
            return nil
        }
    }

    private static func embedded(_ picture: Data) -> KeptMetadata? {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        return KeptMetadata(properties: ImageLoader.imageProperties(source, index), metadata: CGImageSourceCopyMetadataAtIndex(source, index, nil))
    }
}
