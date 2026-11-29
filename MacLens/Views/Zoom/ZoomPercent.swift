import Foundation

enum ZoomPercent {
    static let duration = Duration.seconds(1)

    static func text(_ percent: Int, locale: Locale = .current) -> String {
        (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    static func show(
        _ percent: Int, in messages: MessageModel,
        defaults: UserDefaults = .standard, locale: Locale = .current
    ) {
        guard ZoomOptions.showsPercentage.read(defaults) else { return }
        messages.show(text(percent, locale: locale), for: duration)
    }
}
