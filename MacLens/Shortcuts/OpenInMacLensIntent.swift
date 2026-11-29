import AppIntents
import Foundation

struct OpenInMacLensIntent: AppIntent {
    static let title = LocalizedStringResource("Open in MacLens", table: "Shortcuts")
    static let openAppWhenRun = true

    @Parameter(title: LocalizedStringResource("Picture", table: "Shortcuts"), supportedTypeIdentifiers: ["public.image"])
    var picture: IntentFile

    func perform() async throws -> some IntentResult {
        try await ShortcutsActions.open(picture)
        return .result()
    }
}
