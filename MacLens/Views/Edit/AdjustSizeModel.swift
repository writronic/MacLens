import CoreGraphics
import Foundation

struct AdjustSizeModel: Equatable {
    enum Unit: Hashable {
        case pixels, percent
    }

    static let maxSide = 65535.0
    static let maxPixels = 400_000_000.0

    let source: CGSize
    let base: CGSize
    let turned: Bool
    let bytes: Int?
    let locale: Locale
    private(set) var unit = Unit.pixels
    private(set) var proportional = true
    private(set) var widthText: String
    private(set) var heightText: String

    init(source: CGSize, crop: CGSize? = nil, size: CGSize? = nil, turned: Bool = false, bytes: Int? = nil, locale: Locale = .current) {
        self.source = source
        self.turned = turned
        self.bytes = bytes
        self.locale = locale
        let upright = crop ?? source
        let seen = turned ? CGSize(width: upright.height, height: upright.width) : upright
        base = seen
        let shown = size.map { turned ? CGSize(width: $0.height, height: $0.width) : $0 } ?? seen
        widthText = ""
        heightText = ""
        widthText = format(shown.width)
        heightText = format(shown.height)
    }

    var result: CGSize? {
        let whole = unit == .pixels
        guard let wide = number(widthText, whole: whole), let high = number(heightText, whole: whole) else { return nil }
        if whole { return CGSize(width: wide, height: high) }
        return CGSize(width: max(1, (base.width * wide / 100).rounded()), height: max(1, (base.height * high / 100).rounded()))
    }

    var canApply: Bool {
        guard let result else { return false }
        return result.width <= Self.maxSide && result.height <= Self.maxSide && result.width * result.height <= Self.maxPixels
    }

    var stored: CGSize? {
        guard let result, result != base else { return nil }
        return turned ? CGSize(width: result.height, height: result.width) : result
    }

    var estimatedBytes: Int? {
        guard let result, let bytes, source.width * source.height > 0 else { return nil }
        return Int(exactly: (Double(bytes) * result.width * result.height / (source.width * source.height)).rounded())
    }

    var resultingSize: String {
        guard let estimatedBytes, let bytes else { return "" }
        let now = Int64(estimatedBytes).formatted(ByteCountFormatStyle(style: .file).locale(locale))
        let was = Int64(bytes).formatted(ByteCountFormatStyle(style: .file).locale(locale))
        return String(localized: "\(now) (was \(was))", table: "Edit")
    }

    mutating func type(width text: String) {
        widthText = text
        if proportional { heightText = linked(text, ratio: base.height / base.width) }
    }

    mutating func type(height text: String) {
        heightText = text
        if proportional { widthText = linked(text, ratio: base.width / base.height) }
    }

    mutating func scale(proportionally on: Bool) {
        proportional = on
        if on { heightText = linked(widthText, ratio: base.height / base.width) }
    }

    mutating func switchUnit(to next: Unit) {
        guard next != unit else { return }
        let now = result
        unit = next
        guard let now else {
            widthText = ""
            heightText = ""
            return
        }
        widthText = format(next == .pixels ? now.width : 100 * now.width / base.width)
        heightText = format(next == .pixels ? now.height : 100 * now.height / base.height)
    }

    private func linked(_ text: String, ratio: Double) -> String {
        guard let value = number(text, whole: unit == .pixels) else { return "" }
        return format(unit == .pixels ? max(1, (value * ratio).rounded()) : value)
    }

    private func format(_ value: Double) -> String {
        let style = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...(unit == .pixels ? 0 : 2))).locale(locale)
        return value.formatted(style)
    }

    private func number(_ text: String, whole: Bool) -> Double? {
        var digits = ""
        for character in text.trimmingCharacters(in: .whitespaces) {
            if character.isWholeNumber, let digit = character.wholeNumberValue {
                digits += String(digit)
            } else if !whole, String(character) == (locale.decimalSeparator ?? "."), !digits.contains(".") {
                digits += "."
            } else {
                return nil
            }
        }
        guard let value = Double(digits), value.isFinite, value > 0 else { return nil }
        return value
    }
}
