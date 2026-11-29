import AppIntents
import Foundation
import MacLensInterface

nonisolated enum ShortcutsFormat: String, AppEnum {
    case png, jpeg, heic, avif, tiff, gif, bmp, webp, jpegXL

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Format", table: "Shortcuts"))
    static let caseDisplayRepresentations: [ShortcutsFormat: DisplayRepresentation] = [
        .png: DisplayRepresentation(title: LocalizedStringResource("PNG", table: "Shortcuts")),
        .jpeg: DisplayRepresentation(title: LocalizedStringResource("JPEG", table: "Shortcuts")),
        .heic: DisplayRepresentation(title: LocalizedStringResource("HEIC", table: "Shortcuts")),
        .avif: DisplayRepresentation(title: LocalizedStringResource("AVIF", table: "Shortcuts")),
        .tiff: DisplayRepresentation(title: LocalizedStringResource("TIFF", table: "Shortcuts")),
        .gif: DisplayRepresentation(title: LocalizedStringResource("GIF", table: "Shortcuts")),
        .bmp: DisplayRepresentation(title: LocalizedStringResource("BMP", table: "Shortcuts")),
        .webp: DisplayRepresentation(title: LocalizedStringResource("WebP", table: "Shortcuts")),
        .jpegXL: DisplayRepresentation(title: LocalizedStringResource("JPEG XL", table: "Shortcuts")),
    ]

    var picture: PictureFormat {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        case .avif: .avif
        case .tiff: .tiff
        case .gif: .gif
        case .bmp: .bmp
        case .webp: .webp
        case .jpegXL: .jpegXL
        }
    }

    nonisolated var name: String {
        Self.caseDisplayRepresentations[self].map { String(localized: $0.title) } ?? rawValue
    }
}

struct ConvertPictureIntent: AppIntent {
    static let title = LocalizedStringResource("Convert Picture", table: "Shortcuts")

    @Parameter(title: LocalizedStringResource("Picture", table: "Shortcuts"), supportedTypeIdentifiers: ["public.image"])
    var picture: IntentFile

    @Parameter(title: LocalizedStringResource("Format", table: "Shortcuts"), default: .png)
    var format: ShortcutsFormat

    @Parameter(title: LocalizedStringResource("Quality", table: "Shortcuts"), inclusiveRange: (1, 100))
    var quality: Int?

    @AppDependency private var resizer: any BatchResizing
    @AppDependency private var editor: any PictureEditing
    @AppDependency private var loader: any ImageLoading

    static var parameterSummary: some ParameterSummary {
        Summary("Convert \(\.$picture) to \(\.$format)", table: "Shortcuts") {
            \.$quality
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        .result(value: try await ShortcutsActions.convert(picture, to: format, quality: quality, resizer: resizer, editor: editor, loader: loader))
    }
}
