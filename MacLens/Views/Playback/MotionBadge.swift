import AppKit
import MacLensInterface
import SwiftUI

struct MotionBadge: View {
    enum Look {
        case idle, pointerOver, playing

        var symbol: String { self == .pointerOver ? "livephoto.play" : "livephoto" }

        var fill: NSColor {
            self == .idle
                ? NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0, alpha: 0.65) : NSColor(white: 0.965, alpha: 0.84) }
                : NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0, alpha: 0.78) : NSColor(white: 0.965, alpha: 1) }
        }
    }

    static let edge: CGFloat = 12

    @ObservedObject var model: MotionPhotoModel
    @ObservedObject var margins: PictureMarginsModel
    @Environment(\.slideshowRuns) private var slideshowRuns
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var isOver = false

    static func inset(_ margins: PictureMargins, _ direction: LayoutDirection) -> EdgeInsets {
        EdgeInsets(top: margins.top + edge, leading: (direction == .rightToLeft ? margins.right : margins.left) + edge, bottom: 0, trailing: 0)
    }

    static func look(isPlaying: Bool, isOver: Bool) -> Look {
        isPlaying ? .playing : isOver ? .pointerOver : .idle
    }

    static func label(_ kind: MotionClipKind, isPlaying: Bool) -> Text {
        if isPlaying { return Text("Stop", tableName: "Playback") }
        return kind == .livePhoto ? Text("Play Live Photo", tableName: "Playback") : Text("Play Motion Photo", tableName: "Playback")
    }

    var body: some View {
        if let kind = model.badgeKind, !slideshowRuns {
            let look = Self.look(isPlaying: model.isPlaying, isOver: isOver)
            Button { model.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: look.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 14, height: 14)
                    Text("LIVE", tableName: "Playback")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.4)
                        .frame(height: 14)
                }
                .foregroundStyle(.primary)
                .padding(.leading, 6)
                .padding(.trailing, 8)
                .frame(height: 22)
                .background(Color(nsColor: look.fill), in: Capsule())
                .overlay(Capsule().strokeBorder(MessageOverlay.border, lineWidth: 0.5))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Self.label(kind, isPlaying: model.isPlaying))
            .onHover { isOver = $0 }
            .padding(Self.inset(margins.margins, layoutDirection))
        }
    }
}
