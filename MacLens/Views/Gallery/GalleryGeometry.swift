import CoreGraphics

nonisolated struct GalleryGeometry: Equatable, Sendable {
    nonisolated enum Axis: Sendable {
        case horizontal, vertical
    }

    nonisolated struct Request: Equatable, Sendable {
        let box: CGSize
        let filling: Bool

        func covers(_ other: Request) -> Bool {
            filling == other.filling && box.width >= other.box.width && box.height >= other.box.height
        }
    }

    static let quantum: CGFloat = 128

    var shape: GalleryOptions.Shape
    var side: CGFloat
    var axis: Axis
    var scale: CGFloat
    var pad = CGSize.zero

    func picture(aspect: CGFloat) -> CGSize {
        let edge = aligned(side)
        switch shape {
        case .square, .squareFill:
            return CGSize(width: edge, height: edge)
        case .fit, .fill:
            switch axis {
            case .horizontal: return CGSize(width: aligned(side * aspect), height: edge)
            case .vertical: return CGSize(width: edge, height: aligned(side / aspect))
            }
        }
    }

    func picture(for pixelSize: CGSize?) -> CGSize {
        picture(aspect: Self.aspect(of: pixelSize))
    }

    func cell(aspect: CGFloat) -> CGSize {
        let picture = picture(aspect: aspect)
        return CGSize(width: picture.width + pad.width, height: picture.height + pad.height)
    }

    func cell(for pixelSize: CGSize?) -> CGSize {
        cell(aspect: Self.aspect(of: pixelSize))
    }

    func request(for pixelSize: CGSize?) -> Request {
        let aspect = Self.aspect(of: pixelSize)
        let picture = picture(aspect: aspect)
        var box = CGSize(width: (picture.width * scale).rounded(), height: (picture.height * scale).rounded())
        if pad != .zero {
            let width = (box.width / Self.quantum).rounded(.up) * Self.quantum
            box = CGSize(width: width, height: (width / (shape == .square || shape == .squareFill ? 1 : aspect)).rounded())
        }
        return Request(box: box, filling: shape == .fill || shape == .squareFill)
    }

    static func aspect(of size: CGSize?) -> CGFloat {
        guard let size, size.width > 0, size.height > 0 else { return 1 }
        return min(2, max(0.5, size.width / size.height))
    }

    private func aligned(_ value: CGFloat) -> CGFloat {
        (value * scale).rounded() / scale
    }
}
