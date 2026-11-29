import AppKit
import SwiftUI

@MainActor
final class RepeatStepper {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    private(set) var holding: Task<Void, Never>?
    var delay = Duration.seconds(NSEvent.keyRepeatDelay)
    var pace: Duration
    private let sleep: Sleep

    init(pace: Duration = .seconds(ViewerOptions.stepInterval.fallback), sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.pace = pace
        self.sleep = sleep
    }

    func matchKeyRepeat(atLeast interval: Double) {
        delay = .seconds(NSEvent.keyRepeatDelay)
        pace = .seconds(max(interval, NSEvent.keyRepeatInterval))
    }

    func press(_ step: @escaping @MainActor () -> Void) {
        guard holding == nil else { return }
        step()
        holding = Task { [sleep, delay, pace] in
            var wait = delay
            while !Task.isCancelled {
                try? await sleep(wait)
                guard !Task.isCancelled else { return }
                step()
                wait = pace
            }
        }
    }

    func release() {
        holding?.cancel()
        holding = nil
    }
}

struct EdgeArrow: View {
    static let diameter: CGFloat = 44
    static let inset: CGFloat = 16

    let side: HoverSide
    let shown: Bool
    @ObservedObject var model: ViewerModel
    let hover: HoverModel
    @Environment(\.archiveSteps) private var steps
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var stepper = RepeatStepper()
    @State private var hovered = false

    var body: some View {
        Image(systemName: side == .left ? "chevron.left" : "chevron.right")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: Self.diameter, height: Self.diameter)
            .background(MessageOverlay.fill, in: Circle())
            .overlay(Circle().fill(Self.tint.opacity(hovered ? 1 : 0)))
            .overlay(Circle().strokeBorder(Contrast.border(contrast), lineWidth: Contrast.width(0.5, contrast)))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !NSEvent.modifierFlags.contains(.control) {
                            stepper.matchKeyRepeat(atLeast: ViewerOptions.stepInterval.read(model.defaults))
                            stepper.press(step)
                        }
                    }
                    .onEnded { _ in stepper.release() }
            )
            .onHover {
                hovered = $0
                hover.overArrow($0 ? side : nil)
            }
            .contextMenu { NavigationItems(model: model, steps: steps) }
            .accessibilityElement()
            .accessibilityLabel(side == .left ? Text("Previous Item", tableName: "ViewTools") : Text("Next Item", tableName: "ViewTools"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { step() }
            .opacity(shown ? 1 : 0)
            .animation(Motion.animation(shown ? .easeOut(duration: 0.3) : .easeOut(duration: 0.45), reduced: reduceMotion), value: shown)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .onChange(of: shown) { if !$0 { stepper.release() } }
            .onDisappear { stepper.release() }
            .padding(side == .left ? .leading : .trailing, Self.inset)
    }

    static func step(_ side: HoverSide, on model: ViewerModel) {
        if side == .left { model.previous() } else { model.next() }
    }

    private var step: @MainActor () -> Void {
        { [model, side] in Self.step(side, on: model) }
    }

    private static let tint = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.12) : NSColor(white: 0, alpha: 0.08)
    })
}
