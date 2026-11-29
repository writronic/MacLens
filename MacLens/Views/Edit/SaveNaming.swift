import Foundation
import MacLensInterface
import UniformTypeIdentifiers

nonisolated enum SaveNaming {
    static func type(of format: PictureFormat) -> UTType? {
        UTType(format.rawValue)
    }

    static func title(of format: PictureFormat) -> String {
        switch format {
        case .webp: "WebP"
        case .jpegXL: "JPEG XL"
        default: (type(of: format)?.preferredFilenameExtension ?? format.rawValue).uppercased()
        }
    }

    static func hasQuality(_ format: PictureFormat) -> Bool {
        switch format {
        case .jpeg, .heic, .avif, .webp, .jpegXL: true
        case .png, .tiff, .gif, .bmp: false
        }
    }

    static func fileExtension(of format: PictureFormat) -> String {
        format == .jpeg ? "jpg" : type(of: format)?.preferredFilenameExtension ?? ""
    }

    static func name(_ name: String, as format: PictureFormat) -> String {
        let current = (name as NSString).pathExtension
        if let wanted = type(of: format), let known = UTType(filenameExtension: current), known == wanted || known.conforms(to: wanted) || (wanted == .heic && known == .heif) {
            return name
        }
        let base = UTType(filenameExtension: current)?.conforms(to: .image) == true ? (name as NSString).deletingPathExtension : name
        return "\(base).\(fileExtension(of: format))"
    }

    static func untitled(at date: Date, format: PictureFormat, timeZone: TimeZone = .current, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        var calendar = calendar
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let day = String(format: "%04ld-%02ld-%02ld", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let time = String(format: "%02ld.%02ld.%02ld", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        let words = String(format: String(localized: "Untitled %1$@ at %2$@", table: "Edit"), day, time)
        return "\(words).\(fileExtension(of: format))"
    }
}
