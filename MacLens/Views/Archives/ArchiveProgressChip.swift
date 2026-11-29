import AppKit
import SwiftUI

struct ArchiveProgressChip: View {
    nonisolated struct Place: Equatable {
        static let edge: CGFloat = 16
        static let near: CGFloat = 8

        let bottom: CGFloat
        let trailing: CGFloat

        init(areaWidth: CGFloat, chipWidth: CGFloat, lift: CGFloat, bar: CGFloat, strip: GalleryOptions.Edge?) {
            trailing = Self.edge
            let clear = strip == .bottom ? Self.near : Self.edge
            let barEnd = (areaWidth + HoverBarLayout(areaWidth: areaWidth).width) / 2
            bottom = bar + (lift > 0 && areaWidth - trailing - chipWidth < barEnd ? lift + Self.near : clear)
        }
    }

    private struct Width: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    @ObservedObject var progress: ArchiveProgress
    @ObservedObject var messages: MessageModel
    let strip: GalleryOptions.Edge?
    let areaWidth: CGFloat
    @State private var width: CGFloat = 90
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let place = Place(areaWidth: areaWidth, chipWidth: width, lift: messages.lift, bar: messages.barHeight, strip: strip)
        HStack(spacing: 6) {
            ProgressView(value: Double(progress.decided), total: Double(max(progress.total, 1)))
                .progressViewStyle(.circular)
                .controlSize(.small)
                .tint(Color.primary)
                .frame(width: 14, height: 14)
            Text("\(progress.decided) of \(progress.total)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 24)
        .background(Capsule().fill(Color(nsColor: MotionBadge.Look.idle.fill)))
        .overlay(Capsule().strokeBorder(Contrast.border(contrast), lineWidth: Contrast.width(0.5, contrast)))
        .background(GeometryReader { Color.clear.preference(key: Width.self, value: $0.size.width) })
        .onPreferenceChange(Width.self) { if $0 > 0 { width = $0 } }
        .padding(.trailing, place.trailing)
        .padding(.bottom, place.bottom)
        .animation(Motion.animation(.easeOut(duration: 0.2), reduced: reduceMotion), value: place)
        .opacity(progress.shows ? 1 : 0)
        .animation(Motion.animation(.easeOut(duration: 0.2), reduced: reduceMotion), value: progress.shows)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(Text("Pages Read", tableName: "Archives"))
        .accessibilityValue(Text("\(progress.decided) of \(progress.total)"))
        .accessibilityHidden(!progress.shows)
    }
}
