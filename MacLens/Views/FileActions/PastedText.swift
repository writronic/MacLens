import Foundation

nonisolated enum PastedSource: Equatable, Sendable {
    case none
    case file(URL)
    case web(URL)
    case base64(Data, name: String)
}

nonisolated enum PastedText {
    @concurrent static func resolve(_ text: String, exists: @Sendable (URL) async -> Bool) async -> PastedSource {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .none }
        if trimmed.hasPrefix("data:"), let marker = trimmed.prefix(100).range(of: ";base64,") {
            return picture(String(trimmed[marker.upperBound...]))
        }
        if let url = path(trimmed), await exists(url) { return .file(url) }
        if let url = address(trimmed) { return .web(url) }
        return picture(trimmed)
    }

    static func name(of data: Data) -> String? {
        guard data.count >= 12 else { return nil }
        let head = [UInt8](data.prefix(12))
        func has(_ bytes: [UInt8], at start: Int = 0) -> Bool { head[start...].starts(with: bytes) }
        func has(_ text: String, at start: Int = 0) -> Bool { has(Array(text.utf8), at: start) }
        if has([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "Untitled.png" }
        if has([0xFF, 0xD8, 0xFF]) { return "Untitled.jpg" }
        if has("GIF87a") || has("GIF89a") { return "Untitled.gif" }
        if has([0x49, 0x49, 0x2A, 0x00]) || has([0x4D, 0x4D, 0x00, 0x2A]) { return "Untitled.tiff" }
        if has("BM"), data.count >= 26 { return "Untitled.bmp" }
        if has("RIFF"), has("WEBP", at: 8) { return "Untitled.webp" }
        guard has("ftyp", at: 4) else { return nil }
        switch String(decoding: head[8...], as: UTF8.self) {
        case "avif", "avis": return "Untitled.avif"
        case "heic", "heix", "hevc", "hevx", "mif1", "msf1": return "Untitled.heic"
        default: return nil
        }
    }

    private static func picture(_ text: String) -> PastedSource {
        guard let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters), let name = name(of: data) else { return .none }
        return .base64(data, name: name)
    }

    private static func path(_ text: String) -> URL? {
        guard text.utf8.count <= 1024, !text.contains(where: \.isNewline) else { return nil }
        if text.hasPrefix("file://") { return URL(string: text).flatMap { $0.isFileURL ? $0 : nil } }
        if text.hasPrefix("/") { return URL(filePath: text) }
        if text.hasPrefix("~") { return URL(filePath: NSString(string: text).expandingTildeInPath) }
        return nil
    }

    private static func address(_ text: String) -> URL? {
        let head = text.prefix(8).lowercased()
        guard head.hasPrefix("http://") || head.hasPrefix("https://"), !text.contains(where: \.isWhitespace),
              let url = URL(string: text), url.host()?.isEmpty == false else { return nil }
        return url
    }
}
