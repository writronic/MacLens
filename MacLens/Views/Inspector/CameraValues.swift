import Foundation
import MacLensInterface

nonisolated struct CameraChoice: Equatable, Sendable {
    let code: Int
    let title: String
}

nonisolated enum CameraEntry: Equatable, Sendable {
    case clear
    case set(MetadataValue)
    case invalid
}

nonisolated struct CameraRow: Equatable, Identifiable, Sendable {
    enum Control: Equatable, Sendable {
        case plain
        case text
        case number
        case table([CameraChoice])
    }

    let field: CameraField
    let label: String
    let words: String
    let value: MetadataValue
    let draft: String
    let control: Control

    var id: CameraField { field }

    var title: String { InspectorFormat.label(label) }

    var code: Int? {
        guard case .code(let code) = value else { return nil }
        return code
    }
}

nonisolated enum CameraValues {
    static let editable: Set<CameraField> = [
        .make, .model, .lensMake, .lensModel, .exposureTime, .fNumber, .maxAperture, .exposureBias, .exposureProgram, .isoSpeed,
        .focalLength, .focalLength35mm, .digitalZoom, .meteringMode, .flashEnergy, .lightSource, .whiteBalance, .contrast,
        .saturation, .sharpness, .brightness,
    ]

    private static let reciprocalTolerance = 0.005
    private static let reciprocalLimit = 1_000_000.0

    static func rows(for info: PictureInfo, locale: Locale) -> [CameraRow] {
        let writes = info.writes.contains(.exif)
        return CameraField.allCases.compactMap { field in
            guard let value = info.camera[field] else { return nil }
            return CameraRow(
                field: field, label: label(field), words: words(field, value, locale), value: value,
                draft: draft(field, value, locale), control: control(field, value, editable: writes && editable.contains(field))
            )
        }
    }

    static func entry(_ text: String, for row: CameraRow, locale: Locale) -> CameraEntry {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .clear }
        switch row.control {
        case .text:
            return .set(.text(text))
        case .number:
            guard let number = number(text, row.field, locale) else { return .invalid }
            return .set(.number(number))
        case .plain, .table:
            return .invalid
        }
    }

    static func words(_ field: CameraField, _ value: MetadataValue, _ locale: Locale) -> String {
        switch (field, value) {
        case (.exposureTime, .number(let seconds)):
            if let n = reciprocal(seconds) { return String(localized: "1/\(number(Double(n), locale)) s", table: "Inspector") }
            return String(localized: "\(number(seconds, locale)) s", table: "Inspector")
        case (.fNumber, .number(let n)), (.maxAperture, .number(let n)):
            return String(localized: "ƒ/\(number(n, locale))", table: "Inspector")
        case (.exposureBias, .number(let n)):
            return String(localized: "\(number(n, locale, signed: true)) EV", table: "Inspector")
        case (.isoSpeed, .number(let n)):
            return String(localized: "ISO \(number(n, locale))", table: "Inspector")
        case (.focalLength, .number(let n)), (.focalLength35mm, .number(let n)):
            return String(localized: "\(number(n, locale)) mm", table: "Inspector")
        case (.flash, .code(let code)):
            return flash(code)
        case (_, .number(let n)):
            return number(n, locale)
        case (_, .text(let text)):
            return text
        case (_, .code(let code)):
            return table(field).first { $0.code == code }?.title ?? String(code)
        }
    }

    static func flash(_ code: Int) -> String {
        guard (0...0x7F).contains(code) else { return String(code) }
        var parts: [String] = []
        if code & 0x20 != 0 {
            parts.append(String(localized: "No Flash Function", table: "Inspector"))
        } else {
            parts.append(
                code & 1 != 0 ? String(localized: "Fired", table: "Inspector") : String(localized: "Did Not Fire", table: "Inspector"))
        }
        switch (code >> 1) & 3 {
        case 2: parts.append(String(localized: "Return Light Not Detected", table: "Inspector"))
        case 3: parts.append(String(localized: "Return Light Detected", table: "Inspector"))
        default: break
        }
        switch (code >> 3) & 3 {
        case 1: parts.append(String(localized: "Forced On", table: "Inspector"))
        case 2: parts.append(String(localized: "Forced Off", table: "Inspector"))
        case 3: parts.append(String(localized: "Auto", table: "Inspector"))
        default: break
        }
        if code & 0x40 != 0 { parts.append(String(localized: "Red-Eye Reduction", table: "Inspector")) }
        return parts.joined(separator: ", ")
    }

    private static func control(_ field: CameraField, _ value: MetadataValue, editable: Bool) -> CameraRow.Control {
        guard editable else { return .plain }
        switch value {
        case .text: return .text
        case .number: return .number
        case .code(let code):
            let choices = table(field)
            return .table(choices.contains { $0.code == code } ? choices : choices + [CameraChoice(code: code, title: String(code))])
        }
    }

    private static func draft(_ field: CameraField, _ value: MetadataValue, _ locale: Locale) -> String {
        switch (field, value) {
        case (.exposureTime, .number(let seconds)):
            if let n = reciprocal(seconds) { return "1/\(number(Double(n), locale))" }
            return number(seconds, locale)
        case (.exposureBias, .number(let n)): return number(n, locale, signed: true)
        case (_, .number(let n)): return number(n, locale)
        case (_, .text(let text)): return text
        case (_, .code): return ""
        }
    }

    private static func reciprocal(_ seconds: Double) -> Int? {
        guard seconds > 0, seconds < 1 else { return nil }
        let n = (1 / seconds).rounded()
        guard n >= 2, n <= reciprocalLimit, abs(1 / seconds - n) <= n * reciprocalTolerance else { return nil }
        return Int(n)
    }

    private static func style(_ locale: Locale, signed: Bool = false) -> FloatingPointFormatStyle<Double> {
        .number.precision(.fractionLength(0...2)).grouping(.never)
            .sign(strategy: signed ? .always(includingZero: false) : .automatic).locale(locale)
    }

    private static func number(_ value: Double, _ locale: Locale, signed: Bool = false) -> String {
        value.formatted(style(locale, signed: signed))
    }

    private static func number(_ text: String, _ field: CameraField, _ locale: Locale) -> Double? {
        if field == .exposureTime, text.contains("/") {
            let parts = text.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, let top = value(String(parts[0]), locale), let bottom = value(String(parts[1]), locale),
                  top > 0, bottom > 0
            else { return nil }
            return top / bottom
        }
        guard let number = value(text, locale), field == .exposureBias || field == .brightness || number >= 0, field != .exposureTime || number > 0 else {
            return nil
        }
        return number
    }

    private static func value(_ text: String, _ locale: Locale) -> Double? {
        let shown = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        let trimmed = Substring(shown.trimmingCharacters(in: .whitespacesAndNewlines))
        let body = trimmed.first == "+" ? trimmed.dropFirst() : trimmed
        let digits = body.first == "-" ? body.dropFirst() : body
        let separator = locale.decimalSeparator ?? "."
        guard !digits.isEmpty, digits.allSatisfy({ $0.isWholeNumber || String($0) == separator }),
              digits.filter({ !$0.isWholeNumber }).count <= 1,
              let number = try? Double(String(body), format: style(locale), lenient: false), number.isFinite
        else { return nil }
        return number
    }
}

nonisolated extension CameraValues {
    private static func label(_ field: CameraField) -> String {
        switch field {
        case .make: String(localized: "Make", table: "Inspector")
        case .model: String(localized: "Model", table: "Inspector")
        case .lensMake: String(localized: "Lens Make", table: "Inspector")
        case .lensModel: String(localized: "Lens Model", table: "Inspector")
        case .exposureTime: String(localized: "Exposure Time", table: "Inspector")
        case .fNumber: String(localized: "FNumber", table: "Inspector")
        case .maxAperture: String(localized: "Max Aperture Value", table: "Inspector")
        case .exposureBias: String(localized: "Exposure Bias Value", table: "Inspector")
        case .exposureProgram: String(localized: "Exposure Program", table: "Inspector")
        case .isoSpeed: String(localized: "ISO Speed Ratings", table: "Inspector")
        case .focalLength: String(localized: "Focal Length", table: "Inspector")
        case .focalLength35mm: String(localized: "Focal Length In 35mm Film", table: "Inspector")
        case .digitalZoom: String(localized: "Digital Zoom Ratio", table: "Inspector")
        case .meteringMode: String(localized: "Metering Mode", table: "Inspector")
        case .flash: String(localized: "Flash", table: "Inspector")
        case .flashEnergy: String(localized: "Flash Energy", table: "Inspector")
        case .lightSource: String(localized: "Light Source", table: "Inspector")
        case .whiteBalance: String(localized: "White Balance", table: "Inspector")
        case .contrast: String(localized: "Contrast", table: "Inspector")
        case .saturation: String(localized: "Saturation", table: "Inspector")
        case .sharpness: String(localized: "Sharpness", table: "Inspector")
        case .brightness: String(localized: "Brightness Value", table: "Inspector")
        case .colorSpace: String(localized: "Color Space", table: "Inspector")
        case .compression: String(localized: "Compression", table: "Inspector")
        case .compressedBitsPerPixel: String(localized: "Compressed Bits Per Pixel", table: "Inspector")
        case .photometricInterpretation: String(localized: "Photometric Interpretation", table: "Inspector")
        case .resolutionUnit: String(localized: "Resolution Unit", table: "Inspector")
        case .exifVersion: String(localized: "Exif Version", table: "Inspector")
        }
    }

    private static func table(_ field: CameraField) -> [CameraChoice] {
        func c(_ code: Int, _ title: String) -> CameraChoice { CameraChoice(code: code, title: title) }
        return switch field {
        case .exposureProgram: [
            c(0, String(localized: "Not Defined", table: "Inspector")),
            c(1, String(localized: "Manual", table: "Inspector")),
            c(2, String(localized: "Normal Program", table: "Inspector")),
            c(3, String(localized: "Aperture Priority", table: "Inspector")),
            c(4, String(localized: "Shutter Priority", table: "Inspector")),
            c(5, String(localized: "Creative Program", table: "Inspector")),
            c(6, String(localized: "Action Program", table: "Inspector")),
            c(7, String(localized: "Portrait Mode", table: "Inspector")),
            c(8, String(localized: "Landscape Mode", table: "Inspector")),
        ]
        case .meteringMode: [
            c(0, String(localized: "Unknown", table: "Inspector")),
            c(1, String(localized: "Average", table: "Inspector")),
            c(2, String(localized: "Center-Weighted Average", table: "Inspector")),
            c(3, String(localized: "Spot", table: "Inspector")),
            c(4, String(localized: "Multi-Spot", table: "Inspector")),
            c(5, String(localized: "Pattern", table: "Inspector")),
            c(6, String(localized: "Partial", table: "Inspector")),
            c(255, String(localized: "Other", table: "Inspector")),
        ]
        case .lightSource: [
            c(0, String(localized: "Unknown", table: "Inspector")),
            c(1, String(localized: "Daylight", table: "Inspector")),
            c(2, String(localized: "Fluorescent", table: "Inspector")),
            c(3, String(localized: "Tungsten", table: "Inspector")),
            c(4, String(localized: "Flash", table: "Inspector")),
            c(9, String(localized: "Fine Weather", table: "Inspector")),
            c(10, String(localized: "Cloudy", table: "Inspector")),
            c(11, String(localized: "Shade", table: "Inspector")),
            c(12, String(localized: "Daylight Fluorescent", table: "Inspector")),
            c(13, String(localized: "Day White Fluorescent", table: "Inspector")),
            c(14, String(localized: "Cool White Fluorescent", table: "Inspector")),
            c(15, String(localized: "White Fluorescent", table: "Inspector")),
            c(16, String(localized: "Warm White Fluorescent", table: "Inspector")),
            c(17, String(localized: "Standard Light A", table: "Inspector")),
            c(18, String(localized: "Standard Light B", table: "Inspector")),
            c(19, String(localized: "Standard Light C", table: "Inspector")),
            c(20, String(localized: "D55", table: "Inspector")),
            c(21, String(localized: "D65", table: "Inspector")),
            c(22, String(localized: "D75", table: "Inspector")),
            c(23, String(localized: "D50", table: "Inspector")),
            c(24, String(localized: "ISO Studio Tungsten", table: "Inspector")),
            c(255, String(localized: "Other", table: "Inspector")),
        ]
        case .whiteBalance: [
            c(0, String(localized: "Auto", table: "Inspector")),
            c(1, String(localized: "Manual", table: "Inspector")),
        ]
        case .contrast, .sharpness: [
            c(0, String(localized: "Normal", table: "Inspector")),
            c(1, String(localized: "Soft", table: "Inspector")),
            c(2, String(localized: "Hard", table: "Inspector")),
        ]
        case .saturation: [
            c(0, String(localized: "Normal", table: "Inspector")),
            c(1, String(localized: "Low", table: "Inspector")),
            c(2, String(localized: "High", table: "Inspector")),
        ]
        case .colorSpace: [
            c(1, String(localized: "sRGB", table: "Inspector")),
            c(65535, String(localized: "Uncalibrated", table: "Inspector")),
        ]
        case .resolutionUnit: [
            c(1, String(localized: "None", table: "Inspector")),
            c(2, String(localized: "Inches", table: "Inspector")),
            c(3, String(localized: "Centimeters", table: "Inspector")),
        ]
        case .photometricInterpretation: [
            c(0, String(localized: "White Is Zero", table: "Inspector")),
            c(1, String(localized: "Black Is Zero", table: "Inspector")),
            c(2, String(localized: "RGB", table: "Inspector")),
            c(3, String(localized: "Palette", table: "Inspector")),
            c(4, String(localized: "Transparency Mask", table: "Inspector")),
            c(5, String(localized: "CMYK", table: "Inspector")),
            c(6, String(localized: "YCbCr", table: "Inspector")),
            c(8, String(localized: "CIELAB", table: "Inspector")),
        ]
        case .compression: [
            c(1, String(localized: "Uncompressed", table: "Inspector")),
            c(5, String(localized: "LZW", table: "Inspector")),
            c(6, String(localized: "JPEG", table: "Inspector")),
            c(7, String(localized: "JPEG", table: "Inspector")),
            c(8, String(localized: "Deflate", table: "Inspector")),
            c(32773, String(localized: "PackBits", table: "Inspector")),
        ]
        default: []
        }
    }
}
