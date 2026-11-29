import AppKit
import Combine
import CoreGraphics
import SwiftUI

extension ViewerModel {
    func show(position: Int) {
        guard !files.isEmpty else { return }
        let target = min(max(position, 1), files.count) - 1
        guard target != index else { return }
        go(to: target, forward: target > index)
    }
}

nonisolated enum HoverSide: Equatable, Sendable {
    case left, right
}

nonisolated enum HoverRules {
    static let zone: CGFloat = 80

    static func barShows(enabled: Bool, hasPicture: Bool, stepsShown: Bool, pointerInside: Bool) -> Bool {
        enabled && hasPicture && !stepsShown && pointerInside
    }

    static func side(of point: CGPoint?, width: CGFloat) -> HoverSide? {
        guard let point, point.x >= 0, point.x <= width else { return nil }
        let right = width - point.x
        guard min(point.x, right) <= zone else { return nil }
        return point.x <= right ? .left : .right
    }

    static func arrow(near: HoverSide?, enabled: Bool, hasPicture: Bool, steps: Bool) -> HoverSide? {
        enabled && hasPicture && steps ? near : nil
    }
}

@MainActor
final class HoverModel: ObservableObject {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    struct Inputs: Equatable {
        var barEnabled = false
        var hasPicture = false
        var stepsShown = true
    }

    @Published private(set) var inputs = Inputs()
    @Published private(set) var isInside = false
    @Published private(set) var zone: HoverSide?
    @Published private(set) var arrowOver: HoverSide?
    private(set) var hiding: Task<Void, Never>?
    var width: CGFloat = 0
    private var overPicture = false
    private var overBar = false
    private let delay: Duration
    private let sleep: Sleep

    init(delay: Duration = .milliseconds(30), sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.delay = delay
        self.sleep = sleep
    }

    var near: HoverSide? { zone ?? arrowOver }

    var barShown: Bool {
        HoverRules.barShows(enabled: inputs.barEnabled, hasPicture: inputs.hasPicture, stepsShown: inputs.stepsShown, pointerInside: isInside)
    }

    func update(_ inputs: Inputs) {
        if inputs != self.inputs { self.inputs = inputs }
    }

    func move(to point: CGPoint?) {
        overPicture = point != nil
        let side = HoverRules.side(of: point, width: width)
        if side != zone { zone = side }
        refresh()
    }

    func overBar(_ over: Bool) {
        overBar = over
        refresh()
    }

    func overArrow(_ side: HoverSide?) {
        if side != arrowOver { arrowOver = side }
    }

    private func refresh() {
        if overPicture || overBar {
            hiding?.cancel()
            hiding = nil
            if !isInside { isInside = true }
        } else if isInside, hiding == nil {
            hiding = Task { [weak self, sleep, delay] in
                try? await sleep(delay)
                guard !Task.isCancelled, let self else { return }
                hiding = nil
                isInside = false
            }
        }
    }
}

nonisolated struct HoverBarLayout: Equatable, Sendable {
    static let padding: CGFloat = 6
    static let narrowTrailingPadding: CGFloat = 10
    static let spacing: CGFloat = 4
    static let button: CGFloat = 32
    static let height: CGFloat = 44
    static let count: CGFloat = 60
    static let countGap: CGFloat = 8
    static let dividerSlot: CGFloat = 4 + 1 + 4
    static let lift: CGFloat = 12

    let track: CGFloat
    let showsRotateLeft: Bool
    let showsTools: Bool

    init(areaWidth: CGFloat) {
        let wide = areaWidth >= 800
        let medium = areaWidth > 550
        track = wide ? 240 : medium ? 200 : 160
        showsRotateLeft = wide
        showsTools = medium
    }

    var trailingPadding: CGFloat { showsTools ? Self.padding : Self.narrowTrailingPadding }

    var width: CGFloat {
        var items = [Self.button, track + Self.countGap + Self.count, Self.button]
        if showsTools { items += [Self.dividerSlot] + Array(repeating: Self.button, count: showsRotateLeft ? 3 : 2) }
        return Self.padding + trailingPadding + items.reduce(0, +) + Self.spacing * CGFloat(items.count - 1)
    }
}

struct HoverBar: View {
    @ObservedObject var model: ViewerModel
    let layout: HoverBarLayout
    @State private var dragging: Double?

    var body: some View {
        HStack(spacing: HoverBarLayout.spacing) {
            Self.button("chevron.left", Text("Previous Item", tableName: "ViewTools")) { model.previous() }
                .disabled(model.files.isEmpty)
            position
            Self.button("chevron.right", Text("Next Item", tableName: "ViewTools")) { model.next() }
                .disabled(model.files.isEmpty)
            if layout.showsTools {
                MessageOverlay.border.frame(width: 1, height: 20).padding(.horizontal, 4)
                if layout.showsRotateLeft { Self.button("rotate.left", Text("Rotate Left", tableName: "ViewTools")) { model.rotateLeft() } }
                Self.button("rotate.right", Text("Rotate Right", tableName: "ViewTools")) { model.rotateRight() }
                Self.button("arrow.left.and.right.righttriangle.left.righttriangle.right", Text("Flip Horizontal", tableName: "ViewTools")) { model.flip() }
                    .background(Color.primary.opacity(model.orientation.flipped ? 0.12 : 0), in: Circle())
                    .accessibilityAddTraits(model.orientation.flipped ? .isSelected : [])
            }
        }
        .padding(.leading, HoverBarLayout.padding)
        .padding(.trailing, layout.trailingPadding)
        .frame(height: HoverBarLayout.height)
        .background(MessageOverlay.fill, in: Capsule())
        .overlay(Capsule().strokeBorder(MessageOverlay.border, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        .fixedSize()
    }

    static func range(count: Int) -> ClosedRange<Double> { count > 1 ? 1...Double(count) : 0...1 }

    private var position: some View {
        let count = model.files.count
        let shown = min(max(Int((dragging ?? Double(model.index + 1)).rounded()), 1), max(count, 1))
        return HStack(spacing: HoverBarLayout.countGap) {
            Slider(
                value: Binding(get: { dragging ?? Double(model.index + 1) }, set: { dragging = $0 }),
                in: Self.range(count: count),
                label: { Text("Position", tableName: "ViewTools") },
                onEditingChanged: { editing in
                    guard !editing, let value = dragging else { return }
                    dragging = nil
                    model.show(position: Int(value.rounded()))
                }
            )
            .labelsHidden()
            .disabled(count < 2)
            .frame(width: layout.track)
            .accessibilityValue(Text("\(shown) of \(count)"))
            Text("\(shown) of \(count)")
                .font(.system(size: 13))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: HoverBarLayout.count, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private static func button(_ symbol: String, _ title: Text, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20)).frame(width: HoverBarLayout.button, height: HoverBarLayout.button)
        }
        .buttonStyle(BarButtonStyle())
        .accessibilityLabel(title)
    }
}

private struct BarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : 0), in: Circle())
            .contentShape(Circle())
    }
}
