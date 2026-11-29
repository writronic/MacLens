import Combine
import Foundation
import MacLensInterface

struct AdjustSlider: Identifiable {
    let field: WritableKeyPath<Adjustments, Double>
    let title: String
    let range: ClosedRange<Double>
    var neutral = 0.0
    var decimals = 0
    var ends: (low: String, high: String)?

    var id: WritableKeyPath<Adjustments, Double> { field }

    func fitted(_ value: Double) -> Double {
        let scale = pow(10, Double(decimals))
        let rounded = (min(max(value, range.lowerBound), range.upperBound) * scale).rounded() / scale
        return rounded == 0 ? 0 : rounded
    }

    func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)))
    }
}

struct AdjustSection: Identifiable {
    let title: String
    var sliders: [AdjustSlider] = []
    var toggles: [WritableKeyPath<Adjustments, Bool>] = []

    var id: String { title }

    func cleared(_ adjustments: Adjustments) -> Adjustments {
        var next = adjustments
        for slider in sliders { next[keyPath: slider.field] = slider.neutral }
        for toggle in toggles { next[keyPath: toggle] = false }
        return next
    }

    static let light = AdjustSection(title: String(localized: "Light", table: "Edit"), sliders: [
        AdjustSlider(field: \.exposure, title: String(localized: "Exposure", table: "Edit"), range: -2...2, decimals: 2),
        AdjustSlider(field: \.brightness, title: String(localized: "Brightness", table: "Edit"), range: -100...100),
        AdjustSlider(field: \.contrast, title: String(localized: "Contrast", table: "Edit"), range: -100...100),
        AdjustSlider(field: \.highlights, title: String(localized: "Highlights", table: "Edit"), range: -100...100),
        AdjustSlider(field: \.shadows, title: String(localized: "Shadows", table: "Edit"), range: -100...100),
        AdjustSlider(field: \.blacks, title: String(localized: "Black Point", table: "Edit"), range: -50...50),
        AdjustSlider(field: \.whites, title: String(localized: "White Point", table: "Edit"), range: -50...50),
        AdjustSlider(field: \.gamma, title: String(localized: "Gamma", table: "Edit"), range: 0.3...3, neutral: 1, decimals: 2),
    ])

    static let color = AdjustSection(title: String(localized: "Color", table: "Edit"), sliders: [
        AdjustSlider(field: \.saturation, title: String(localized: "Saturation", table: "Edit"), range: -100...100),
        AdjustSlider(field: \.vibrance, title: String(localized: "Vibrance", table: "Edit"), range: -100...100),
        AdjustSlider(field: \.temperature, title: String(localized: "Temperature", table: "Edit"), range: -100...100),
        AdjustSlider(field: \.tint, title: String(localized: "Tint", table: "Edit"), range: -100...100),
        AdjustSlider(field: \.hue, title: String(localized: "Hue", table: "Edit"), range: -180...180),
    ])

    static let effects = AdjustSection(title: String(localized: "Effects", table: "Edit"), sliders: [
        AdjustSlider(field: \.sharpen, title: String(localized: "Sharpness", table: "Edit"), range: 0...100),
        AdjustSlider(field: \.clarity, title: String(localized: "Definition", table: "Edit"), range: 0...100),
        AdjustSlider(field: \.dehaze, title: String(localized: "Dehaze", table: "Edit"), range: 0...100),
        AdjustSlider(field: \.grain, title: String(localized: "Grain", table: "Edit"), range: 0...100),
        AdjustSlider(field: \.vignette, title: String(localized: "Vignette", table: "Edit"), range: 0...100),
        AdjustSlider(field: \.blur, title: String(localized: "Blur", table: "Edit"), range: 0...30),
        AdjustSlider(field: \.sketch, title: String(localized: "Pencil Sketch", table: "Edit"), range: 0...6),
        AdjustSlider(field: \.posterize, title: String(localized: "Posterize", table: "Edit"), range: 0...32),
        AdjustSlider(field: \.solarize, title: String(localized: "Solarize", table: "Edit"), range: 0...100),
    ], toggles: [\.blackAndWhite, \.negative, \.oldMovie])

    static let zones: [(title: String, sliders: [AdjustSlider])] = [
        zone(String(localized: "Shadows", table: "Edit"), \.shadowBalance),
        zone(String(localized: "Midtones", table: "Edit"), \.midtoneBalance),
        zone(String(localized: "Highlights", table: "Edit"), \.highlightBalance),
    ]

    static let balance = AdjustSection(title: String(localized: "Color Balance", table: "Edit"), sliders: zones.flatMap(\.sliders))

    static let filters = AdjustSection(title: String(localized: "Filters", table: "Edit"))

    private static func zone(_ title: String, _ field: WritableKeyPath<Adjustments, ColorBalance>) -> (title: String, sliders: [AdjustSlider]) {
        let axes: [(field: WritableKeyPath<ColorBalance, Double>, low: String, high: String)] = [
            (\.cyanRed, String(localized: "Cyan", table: "Edit"), String(localized: "Red", table: "Edit")),
            (\.magentaGreen, String(localized: "Magenta", table: "Edit"), String(localized: "Green", table: "Edit")),
            (\.yellowBlue, String(localized: "Yellow", table: "Edit"), String(localized: "Blue", table: "Edit")),
        ]
        return (title, axes.map { axis in
            AdjustSlider(
                field: field.appending(path: axis.field), title: [title, axis.low, axis.high].formatted(.list(type: .and)),
                range: -100...100, ends: (axis.low, axis.high)
            )
        })
    }
}

@MainActor
final class AdjustColorModel: ObservableObject {
    @Published private(set) var adjustments = Adjustments()
    private(set) var edit: EditModel?
    private var following: AnyCancellable?
    private var dragging = false

    var filter: AdjustFilter? { AdjustFilter.matching(adjustments) }

    var canClearFilter: Bool { filter != nil && filter != .original }

    func follow(_ edit: EditModel?) {
        setEditing(false)
        self.edit = edit
        adjustments = edit?.pending.adjustments ?? Adjustments()
        following = edit?.adjustmentsChanged.sink { [weak self] in self?.adjustments = $0 }
    }

    func value(of slider: AdjustSlider) -> Double {
        adjustments[keyPath: slider.field]
    }

    func isMoved(_ section: AdjustSection) -> Bool {
        section.cleared(adjustments) != adjustments
    }

    func set(_ slider: AdjustSlider, to value: Double) {
        var next = adjustments
        next[keyPath: slider.field] = slider.fitted(value)
        change(to: next)
    }

    func setEditing(_ editing: Bool) {
        let ended = dragging && !editing
        dragging = editing
        if ended { finish() }
    }

    func set(_ toggle: WritableKeyPath<Adjustments, Bool>, to on: Bool) {
        var next = adjustments
        next[keyPath: toggle] = on
        change(to: next)
    }

    func reset(_ slider: AdjustSlider) {
        set(slider, to: slider.neutral)
    }

    func reset(_ section: AdjustSection) {
        change(to: section.cleared(adjustments))
    }

    func clearFilter() {
        if canClearFilter { resetAll() }
    }

    func resetAll() {
        change(to: Adjustments())
    }

    func choose(_ filter: AdjustFilter) {
        change(to: filter.adjustments)
    }

    private func change(to next: Adjustments) {
        edit?.adjust(next)
        if !dragging { finish() }
    }

    private func finish() {
        edit?.endAdjust(actionName: String(localized: "Adjust Color", table: "Edit"))
    }
}
