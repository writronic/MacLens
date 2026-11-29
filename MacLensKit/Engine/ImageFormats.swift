import Foundation
import ImageIO
import MacLensInterface
import UniformTypeIdentifiers

public enum ImageFormats {
    private static let aliasExtensions = ["jfif", "jpe", "thm", "apng", "orf"]

    private static let ownExtensions = ["qoi", "wbmp", "pcx", "xbm", "xpm", "cut", "psb", "emf", "wmf", "wpg", "pcd", "fpx", "kdc", "mdc", "mef", "x3f", "flif", "svg", "svgz", "b64", "livp"]

    private static let quickLookExtensions = [
        "xcf",
    ]

    private static let listed: Set<UTType> = Set(
        (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0) }
    )

    @TaskLocal static var readsJPEGXL = (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).contains(PictureFormat.jpegXL.rawValue)

    public static let types: Set<UTType> = listed.union((aliasExtensions + ownExtensions + quickLookExtensions + (readsJPEGXL ? [] : ["jxl"])).compactMap { UTType(filenameExtension: $0) })

    private static func isOwn(_ ext: String) -> Bool {
        ownExtensions.contains(ext) || ext == "jxl" && !readsJPEGXL
    }

    public static func isImage(_ url: URL) -> Bool {
        isImage(url, dataless: ThumbnailLoader.isDataless)
    }

    static func isImage(_ url: URL, dataless: (URL) -> Bool) -> Bool {
        var known: [UTType: Bool] = [:]
        return isImage(url, dataless: dataless, known: &known)
    }

    static func isImage(_ url: URL, dataless: (URL) -> Bool = ThumbnailLoader.isDataless, known: inout [UTType: Bool]) -> Bool {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey])
        let ext = url.pathExtension.lowercased()
        if isOwn(ext) || quickLookExtensions.contains(ext) { return values?.isRegularFile == true }
        if !aliasExtensions.contains(ext), let type = values?.contentType, isListed(type, known: &known) { return true }
        guard values?.isRegularFile == true, ext.isEmpty || aliasExtensions.contains(ext) else { return false }
        if dataless(url) { return aliasExtensions.contains(ext) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sniffed = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else { return false }
        return listed.contains { sniffed.conforms(to: $0) }
    }

    private static func isListed(_ type: UTType, known: inout [UTType: Bool]) -> Bool {
        if let seen = known[type] { return seen }
        let found = listed.contains { type.conforms(to: $0) }
        known[type] = found
        return found
    }

    public static func isImageName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        if aliasExtensions.contains(ext) || isOwn(ext) || quickLookExtensions.contains(ext) { return true }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return listed.contains { type.conforms(to: $0) }
    }
}
