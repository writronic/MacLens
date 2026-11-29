import AppIntents
import Foundation
import MacLensInterface

nonisolated enum ShortcutsDisplays: String, AppEnum {
    case main, all

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Displays", table: "Shortcuts"))
    static let caseDisplayRepresentations: [ShortcutsDisplays: DisplayRepresentation] = [
        .main: DisplayRepresentation(title: LocalizedStringResource("Main Display", table: "Shortcuts")),
        .all: DisplayRepresentation(title: LocalizedStringResource("All Displays", table: "Shortcuts")),
    ]
}

nonisolated enum ShortcutsDesktopOption: String, AppEnum {
    case fill, fit, stretch, center, tile

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Option", table: "Shortcuts"))
    static let caseDisplayRepresentations: [ShortcutsDesktopOption: DisplayRepresentation] = [
        .fill: DisplayRepresentation(title: LocalizedStringResource("Fill Screen", table: "Shortcuts")),
        .fit: DisplayRepresentation(title: LocalizedStringResource("Fit to Screen", table: "Shortcuts")),
        .stretch: DisplayRepresentation(title: LocalizedStringResource("Stretch to Fill Screen", table: "Shortcuts")),
        .center: DisplayRepresentation(title: LocalizedStringResource("Center", table: "Shortcuts")),
        .tile: DisplayRepresentation(title: LocalizedStringResource("Tile", table: "Shortcuts")),
    ]

    var style: DesktopPictureOptions.Style {
        switch self {
        case .fill: .fill
        case .fit: .fit
        case .stretch: .stretch
        case .center: .center
        case .tile: .tile
        }
    }
}

struct SetDesktopPictureIntent: AppIntent {
    static let title = LocalizedStringResource("Set Desktop Picture", table: "Shortcuts")

    @Parameter(title: LocalizedStringResource("Picture", table: "Shortcuts"), supportedTypeIdentifiers: ["public.image"])
    var picture: IntentFile

    @Parameter(title: LocalizedStringResource("Displays", table: "Shortcuts"), default: .main)
    var displays: ShortcutsDisplays

    @Parameter(title: LocalizedStringResource("Option", table: "Shortcuts"), default: .fill)
    var option: ShortcutsDesktopOption

    @AppDependency private var editor: any PictureEditing
    @AppDependency private var loader: any ImageLoading

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$picture) as the desktop picture on \(\.$displays)", table: "Shortcuts") {
            \.$option
        }
    }

    func perform() async throws -> some IntentResult {
        try await ShortcutsActions.setDesktop(picture, option: option, displays: displays, editor: editor, loader: loader)
        return .result()
    }
}
