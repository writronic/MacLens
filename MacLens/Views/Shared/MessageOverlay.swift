import AppKit
import Combine
import CoreGraphics
import SwiftUI

@MainActor
final class MessageModel: ObservableObject {
    typealias Sleep = @Sendable (Duration) async throws -> Void
    typealias Post = @MainActor (String) -> Void

    @Published private(set) var text: String?
    @Published var lift: CGFloat = 0
    @Published var barHeight: CGFloat = 0
    private(set) var hiding: Task<Void, Never>?
    private let sleep: Sleep
    private let post: Post

    init(sleep: @escaping Sleep = { try await Task.sleep(for: $0) }, post: @escaping Post = MessageModel.announce) {
        self.sleep = sleep
        self.post = post
    }

    static func announce(_ text: String) {
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    func hide() {
        hiding?.cancel()
        text = nil
    }

    func show(_ text: String, for duration: Duration = .seconds(2)) {
        hiding?.cancel()
        self.text = text
        post(text)
        hiding = Task { [weak self, sleep] in
            try? await sleep(duration)
            guard !Task.isCancelled else { return }
            self?.text = nil
        }
    }
}

struct MessageOverlay: View {
    @ObservedObject var model: MessageModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            if let text = model.text {
                Text(text)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Self.fill, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Contrast.border(contrast), lineWidth: Contrast.width(0.5, contrast)))
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 4)
                    .padding(.horizontal, 20)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .padding(.bottom, model.lift)
        .animation(Motion.animation(.easeOut(duration: 0.2), reduced: reduceMotion), value: model.text)
        .allowsHitTesting(false)
    }

    static let fill = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0, alpha: 0.5) : NSColor(white: 246 / 255, alpha: 0.84)
    })

    static let border = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.16) : NSColor(white: 0, alpha: 0.12)
    })
}
