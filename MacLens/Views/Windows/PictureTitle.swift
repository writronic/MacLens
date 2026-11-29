import CoreGraphics
import Foundation

struct PictureTitle: Equatable {
    static let widestRatio = 48
    static let tallestRatio = 18

    var name: String
    var position: Int
    var count: Int
    var partner: String?
    var partnerPosition: Int?
    var inArchive = false
    var page = 0
    var pageCount = 1
    var path: String?
    var edited: String?

    func title(locale: Locale = .current) -> String {
        let first = path ?? name
        guard let partner, !inArchive else { return first }
        return [first, partner].formatted(.list(type: .and).locale(locale))
    }

    func subtitle(locale: Locale = .current) -> String {
        var parts = [positionText(locale)]
        if partner == nil, pageCount > 1 { parts.append(Self.pageText(page + 1, of: pageCount, locale: locale)) }
        if let edited { parts.append(edited) }
        return Self.join(parts)
    }

    static func pageText(_ number: Int, of count: Int, locale: Locale) -> String {
        String(localized: "Page \(number) of \(count)", locale: locale)
    }

    static func join(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        return parts.dropFirst().reduce(first) { String(localized: "\($0), \($1)") }
    }

    private func positionText(_ locale: Locale) -> String {
        if let partnerPosition { return String(localized: "\(position) and \(partnerPosition) of \(count)", locale: locale) }
        return inArchive ? Self.pageText(position, of: count, locale: locale) : String(localized: "\(position) of \(count)", locale: locale)
    }

    static func sizeText(_ pixelSize: CGSize, ratio: Bool = true, locale: Locale) -> String? {
        guard let width = Int(exactly: pixelSize.width.rounded()), let height = Int(exactly: pixelSize.height.rounded()),
              width > 0, height > 0 else { return nil }
        let divisor = gcd(width, height)
        let (across, down) = (width / divisor, height / divisor)
        let sides = (digits(width, locale), digits(height, locale))
        guard ratio, across <= widestRatio, down <= tallestRatio else { return String(localized: "\(sides.0) × \(sides.1)") }
        return String(localized: "\(sides.0) × \(sides.1) (\(digits(across, locale)):\(digits(down, locale)))")
    }

    private static func digits(_ value: Int, _ locale: Locale) -> String {
        value.formatted(.number.grouping(.never).locale(locale))
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
}
