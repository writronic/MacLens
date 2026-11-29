import CoreGraphics
import Foundation
import UniformTypeIdentifiers

nonisolated enum InspectorFormat {
    static let defaultDPI: CGFloat = 72

    static func number(_ value: Double, _ locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    static func usableDPI(_ raw: CGSize?) -> CGSize? {
        guard let raw, raw.width > 0, raw.height > 0 else { return nil }
        return raw
    }

    static func printSize(pixels: CGSize, dpi raw: CGSize?) -> (cm: CGSize, inches: CGSize) {
        let resolution = usableDPI(raw) ?? CGSize(width: defaultDPI, height: defaultDPI)
        let inches = CGSize(width: pixels.width / resolution.width, height: pixels.height / resolution.height)
        return (CGSize(width: inches.width * 2.54, height: inches.height * 2.54), inches)
    }

    static func megapixels(_ pixels: CGSize) -> Double { pixels.width * pixels.height / 1_000_000 }

    static func aspectRatio(_ pixels: CGSize, locale: Locale) -> String? {
        guard pixels.width >= 1, pixels.height >= 1,
              let width = Int(exactly: pixels.width.rounded()), let height = Int(exactly: pixels.height.rounded()) else { return nil }
        let divisor = gcd(width, height)
        let terms = (width / divisor, height / divisor)
        if max(terms.0, terms.1) > 50 { return number(pixels.width / pixels.height, locale) + ":1" }
        return "\(terms.0):\(terms.1)"
    }

    static func fileSize(_ bytes: Int64, locale: Locale) -> String {
        bytes.formatted(ByteCountFormatStyle(style: .file, locale: locale))
    }

    static func date(_ date: Date, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: locale))
    }

    static func documentType(_ identifier: String) -> String {
        UTType(identifier)?.localizedDescription ?? identifier
    }

    static func label(_ name: String) -> String { String(localized: "\(name):", table: "Inspector") }

    static func imageSize(_ pixels: CGSize, locale: Locale) -> String {
        String(localized: "\(number(pixels.width, locale)) × \(number(pixels.height, locale)) pixels", table: "Inspector")
    }

    static func megapixelsText(_ pixels: CGSize, locale: Locale) -> String {
        String(localized: "\(number(megapixels(pixels), locale)) MP", table: "Inspector")
    }

    static func dpiText(_ raw: CGSize?, locale: Locale) -> String {
        guard let resolution = usableDPI(raw) else { return String(localized: "72 (no DPI)", table: "Inspector") }
        let width = number(resolution.width, locale)
        return resolution.width == resolution.height ? width : "\(width) × \(number(resolution.height, locale))"
    }

    static func printSizeText(pixels: CGSize, dpi: CGSize?, locale: Locale) -> String {
        let size = printSize(pixels: pixels, dpi: dpi)
        let cm = String(localized: "\(number(size.cm.width, locale)) × \(number(size.cm.height, locale)) cm", table: "Inspector")
        let inches = String(localized: "\(number(size.inches.width, locale)) × \(number(size.inches.height, locale)) in", table: "Inspector")
        return "\(cm)\n\(inches)"
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
}
