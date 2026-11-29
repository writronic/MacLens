import AppKit
import Combine
import CoreGraphics
import SwiftUI

@MainActor
final class ZoomNavigatorModel: ObservableObject {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    @Published private(set) var box = ZoomNavigatorModel.unit
    @Published private(set) var isShown = false
    private(set) var hiding: Task<Void, Never>?
    private var magnification: CGFloat = 0
    private var closed = false
    private var hovering = false
    private var dragging = false
    private let delay: Duration
    private let sleep: Sleep

    init(delay: Duration = .milliseconds(2500), sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.delay = delay
        self.sleep = sleep
    }

    func update(box: CGRect, magnification: CGFloat, isFitted: Bool) {
        let zoomed = magnification != self.magnification
        guard box != self.box || zoomed else { return }
        if box != self.box { self.box = box }
        self.magnification = magnification
        if zoomed { closed = false }
        guard !isFitted, box != Self.unit, !closed else { return hide() }
        isShown = true
        schedule()
    }

    func hover(_ inside: Bool) {
        hovering = inside
        if isShown { schedule() }
    }

    func drag(_ active: Bool) {
        dragging = active
        if isShown { schedule() }
    }

    func close() {
        closed = true
        hide()
    }

    private func hide() {
        hiding?.cancel()
        hiding = nil
        hovering = false
        dragging = false
        isShown = false
    }

    private func schedule() {
        hiding?.cancel()
        hiding = nil
        guard !hovering, !dragging else { return }
        hiding = Task { [weak self, sleep, delay] in
            try? await sleep(delay)
            guard !Task.isCancelled else { return }
            self?.isShown = false
        }
    }
}

struct ZoomNavigator: View {
    static let height: CGFloat = 150
    static let widest: CGFloat = 300
    static let inset: CGFloat = 25
    static let corner: CGFloat = 8

    struct Piece {
        let image: CGImage
        let width: CGFloat
    }

    let image: CGImage
    let partner: CGImage?
    let share: CGFloat
    let aspect: CGFloat
    let orientation: Orientation
    let zoom: ZoomModel
    @ObservedObject private var model: ZoomNavigatorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    init(image: CGImage, partner: CGImage? = nil, share: CGFloat = 1, aspect: CGFloat, orientation: Orientation, zoom: ZoomModel) {
        self.image = image
        self.partner = partner
        self.share = share
        self.aspect = aspect
        self.orientation = orientation
        self.zoom = zoom
        _model = ObservedObject(wrappedValue: zoom.navigator)
    }

    static func aspect(of pixels: CGSize, orientation: Orientation) -> CGFloat {
        let across = orientation.swapsSides ? pixels.height : pixels.width
        let down = orientation.swapsSides ? pixels.width : pixels.height
        return across / max(down, 1)
    }

    static func size(aspect: CGFloat) -> CGSize {
        let width = min(height * aspect, widest)
        return CGSize(width: width, height: width / aspect)
    }

    func pieces(across width: CGFloat) -> [Piece] {
        guard let partner else { return [Piece(image: image, width: width)] }
        return [Piece(image: image, width: width * share), Piece(image: partner, width: width * (1 - share))]
    }

    func pieces(in size: CGSize) -> [Piece] {
        pieces(across: orientation.swapsSides ? size.height : size.width)
    }

    var body: some View {
        let size = Self.size(aspect: aspect)
        let tall = orientation.swapsSides ? size.width : size.height
        let pieces = pieces(in: size)
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(pieces.indices, id: \.self) { index in
                    Image(decorative: pieces[index].image, scale: 1)
                        .resizable()
                        .frame(width: pieces[index].width, height: tall)
                }
            }
            .rotationEffect(.degrees(Double(orientation.turns) * 90))
            .scaleEffect(x: orientation.flipped ? -1 : 1)
            .frame(width: size.width, height: size.height)
            .gesture(pan(in: size))
            outline(of: model.box, in: size)
            close
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Self.corner))
        .overlay(RoundedRectangle(cornerRadius: Self.corner).strokeBorder(Contrast.border(contrast), lineWidth: Contrast.width(1, contrast)))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
        .onHover { model.hover($0) }
        .focusable(false)
        .opacity(model.isShown ? 1 : 0)
        .animation(Motion.animation(model.isShown ? nil : .easeOut(duration: 0.5), reduced: reduceMotion), value: model.isShown)
        .allowsHitTesting(model.isShown)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Zoom Navigator", tableName: "ZoomNavigator"))
        .accessibilityHidden(!model.isShown)
        .padding(Self.inset)
    }

    private func pan(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                model.drag(true)
                zoom.pan(toCentre: CGPoint(
                    x: min(max(drag.location.x / size.width, 0), 1),
                    y: min(max(drag.location.y / size.height, 0), 1)
                ))
            }
            .onEnded { _ in model.drag(false) }
    }

    private func outline(of box: CGRect, in size: CGSize) -> some View {
        Rectangle()
            .strokeBorder(Color.white, lineWidth: 2)
            .overlay(Rectangle().stroke(Color.black.opacity(0.5), lineWidth: 1).padding(-0.5))
            .frame(width: box.width * size.width, height: box.height * size.height)
            .offset(x: box.minX * size.width, y: box.minY * size.height)
            .allowsHitTesting(false)
    }

    private var close: some View {
        Button { model.close() } label: {
            Label { Text("Close Zoom Navigator", tableName: "ZoomNavigator") } icon: { Image(systemName: "xmark") }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.plain)
        .font(.system(size: 8, weight: .bold))
        .foregroundStyle(.primary)
        .frame(width: 16, height: 16)
        .background(Self.buttonFill, in: Circle())
        .padding(6)
    }

    private static let buttonFill = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0, alpha: 0.5) : NSColor(white: 246 / 255, alpha: 0.84)
    })
}
