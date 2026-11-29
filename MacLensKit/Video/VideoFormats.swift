import Foundation
import UniformTypeIdentifiers

public enum VideoFormats {
    public static let extensions: Set<String> = [
        "mov", "qt", "mp4", "m4v", "3gp", "3g2", "mpg", "mpeg", "mpe", "m1v", "m2v", "vob", "mts", "m2ts", "m2t", "ts", "trp", "tod", "mod",
        "dv", "avi", "mkv", "mk3d", "webm", "wmv", "asf", "flv", "f4v", "ogv", "ogm", "rm", "rmvb", "divx", "xvid", "mxf", "lrv", "insv",
    ]

    public static let types: Set<UTType> = Set([UTType.movie] + ["com.microsoft.advanced-systems-format"].compactMap { UTType($0) })

    private static let packStart = Data([0x00, 0x00, 0x01, 0xBA])
    private static let packetOffsets = [[0, 188, 376], [4, 196, 388]]

    public static func isVideo(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    static func isListedVideo(_ url: URL, dataless: (URL) -> Bool = ThumbnailLoader.isDataless) -> Bool {
        let kind = url.pathExtension.lowercased()
        guard extensions.contains(kind), (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return false }
        if dataless(url) { return true }
        switch kind {
        case "ts", "m2t":
            guard let bytes = head(of: url, count: 389) else { return false }
            return packetOffsets.contains { offsets in offsets.allSatisfy { $0 < bytes.count && bytes[bytes.startIndex + $0] == 0x47 } }
        case "mod":
            return head(of: url, count: packStart.count) == packStart
        default:
            return true
        }
    }

    private static func head(of url: URL, count: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: count)
    }
}
