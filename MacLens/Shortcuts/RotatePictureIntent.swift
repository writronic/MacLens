import AppIntents
import Foundation
import MacLensInterface

nonisolated enum ShortcutsDirection: String, AppEnum {
    case left, right, half

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Direction", table: "Shortcuts"))
    static let caseDisplayRepresentations: [ShortcutsDirection: DisplayRepresentation] = [
        .left: DisplayRepresentation(title: LocalizedStringResource("Rotate Left", table: "Shortcuts")),
        .right: DisplayRepresentation(title: LocalizedStringResource("Rotate Right", table: "Shortcuts")),
        .half: DisplayRepresentation(title: LocalizedStringResource("Rotate 180°", table: "Shortcuts")),
    ]

    var quarterTurns: Int {
        switch self {
        case .left: 3
        case .right: 1
        case .half: 2
        }
    }
}

struct RotatePictureIntent: AppIntent {
    static let title = LocalizedStringResource("Rotate Picture", table: "Shortcuts")

    @Parameter(title: LocalizedStringResource("Picture", table: "Shortcuts"), supportedTypeIdentifiers: ["public.image"])
    var picture: IntentFile

    @Parameter(title: LocalizedStringResource("Direction", table: "Shortcuts"), default: .right)
    var direction: ShortcutsDirection

    @AppDependency private var editor: any PictureEditing
    @AppDependency private var loader: any ImageLoading

    static var parameterSummary: some ParameterSummary {
        Summary("Rotate \(\.$picture) \(\.$direction)", table: "Shortcuts")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        .result(value: try await ShortcutsActions.rotate(picture, direction: direction, editor: editor, loader: loader))
    }
}
