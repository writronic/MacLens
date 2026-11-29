import Combine
import CoreGraphics
import Foundation

enum ViewToolsMessage {
    static func rotated(_ degrees: Int, locale: Locale = .current) -> String {
        let angle = Measurement(value: Double(degrees), unit: UnitAngle.degrees)
            .formatted(.measurement(width: .narrow, usage: .asProvided).locale(locale))
        return String(localized: "Rotated \(angle)", table: "ViewTools")
    }

    static func flipped(_ on: Bool) -> String {
        on ? String(localized: "Flipped", table: "ViewTools") : String(localized: "Unflipped", table: "ViewTools")
    }

    static var flippedVertically: String { String(localized: "Flipped Vertically", table: "ViewTools") }

    static func background(_ background: PictureBackground) -> String {
        String(localized: "Background: \(background.title)", table: "ViewTools")
    }

    static func lift(barShown: Bool) -> CGFloat {
        barShown ? HoverBarLayout.height + HoverBarLayout.lift : 0
    }
}

@MainActor
final class BackgroundMessage: ObservableObject {
    private let messages: MessageModel
    private let defaults: UserDefaults
    private var current: PictureBackground
    private var watching: AnyCancellable?

    init(messages: MessageModel, defaults: UserDefaults) {
        self.messages = messages
        self.defaults = defaults
        current = ViewToolsOptions.background.read(defaults)
        watching = defaults.changes { [weak self] in
            self?.check()
        }
    }

    private func check() {
        let background = ViewToolsOptions.background.read(defaults)
        guard background != current else { return }
        current = background
        messages.show(ViewToolsMessage.background(background))
    }
}
