import CoreGraphics
import MacLensInterface

nonisolated struct CropGeometry: Equatable, Sendable {
    enum Handle: CaseIterable, Sendable {
        case topLeft, topRight, bottomRight, bottomLeft, top, right, bottom, left

        var isCorner: Bool {
            switch self {
            case .topLeft, .topRight, .bottomRight, .bottomLeft: true
            case .top, .right, .bottom, .left: false
            }
        }

        var movesLeft: Bool { self == .topLeft || self == .bottomLeft || self == .left }
        var movesRight: Bool { self == .topRight || self == .bottomRight || self == .right }
        var movesTop: Bool { self == .topLeft || self == .topRight || self == .top }
        var movesBottom: Bool { self == .bottomLeft || self == .bottomRight || self == .bottom }
    }

    static let startSide: CGFloat = 200
    static let nudge = 1
    static let bigNudge = 10

    let base: CGRect
    let orientation: Orientation
    private(set) var box: CGRect

    init(base: CGRect, orientation: Orientation = Orientation()) {
        self.base = base
        self.orientation = orientation
        box = Self.startBox(in: base.size)
    }

    static func startBox(in size: CGSize) -> CGRect {
        let width = startSide(of: size.width)
        let height = startSide(of: size.height)
        return CGRect(x: ((size.width - width) / 2).rounded(.down), y: ((size.height - height) / 2).rounded(.down), width: width, height: height)
    }

    private static func startSide(of side: CGFloat) -> CGFloat {
        side < 2 * startSide ? max(1, (side / 2).rounded(.down)) : startSide
    }

    var shownSize: CGSize {
        orientation.swapsSides ? CGSize(width: base.height, height: base.width) : base.size
    }

    var shownBox: CGRect { shownRect(ofBase: box) }

    var isWhole: Bool { box == CGRect(origin: .zero, size: base.size) }

    var crop: CGRect { box.offsetBy(dx: base.minX, dy: base.minY) }

    func applied(to edit: PictureEdit) -> PictureEdit {
        var next = edit
        next.crop = crop
        if let size = edit.size {
            next.size = CGSize(
                width: max(1, (size.width * box.width / base.width).rounded()),
                height: max(1, (size.height * box.height / base.height).rounded())
            )
        }
        return next
    }

    func shownPoint(ofBase point: CGPoint) -> CGPoint {
        let mapped = orientation.screenPoint(ofPicturePoint: CGPoint(x: point.x / base.width, y: point.y / base.height))
        return CGPoint(x: (mapped.x * shownSize.width).rounded(), y: (mapped.y * shownSize.height).rounded())
    }

    func basePoint(ofShown point: CGPoint) -> CGPoint {
        let mapped = orientation.picturePoint(ofScreenPoint: CGPoint(x: point.x / shownSize.width, y: point.y / shownSize.height))
        return CGPoint(x: (mapped.x * base.width).rounded(), y: (mapped.y * base.height).rounded())
    }

    func shownRect(ofBase rect: CGRect) -> CGRect {
        Self.rect(shownPoint(ofBase: rect.origin), shownPoint(ofBase: CGPoint(x: rect.maxX, y: rect.maxY)))
    }

    func baseRect(ofShown rect: CGRect) -> CGRect {
        Self.rect(basePoint(ofShown: rect.origin), basePoint(ofShown: CGPoint(x: rect.maxX, y: rect.maxY)))
    }

    private static func rect(_ one: CGPoint, _ other: CGPoint) -> CGRect {
        CGRect(x: min(one.x, other.x), y: min(one.y, other.y), width: abs(one.x - other.x), height: abs(one.y - other.y))
    }

    mutating func nudge(x: Int, y: Int) {
        move(from: box, by: CGSize(width: x, height: y))
    }

    mutating func move(from start: CGRect, by delta: CGSize) {
        let shown = shownRect(ofBase: start)
        let size = shownSize
        let x = min(max(shown.minX + delta.width.rounded(), 0), size.width - shown.width)
        let y = min(max(shown.minY + delta.height.rounded(), 0), size.height - shown.height)
        box = baseRect(ofShown: CGRect(x: x, y: y, width: shown.width, height: shown.height))
    }

    mutating func resize(from start: CGRect, handle: Handle, by delta: CGSize, square: Bool) {
        let shown = shownRect(ofBase: start)
        let size = shownSize
        let dx = delta.width.rounded()
        let dy = delta.height.rounded()
        var left = shown.minX
        var right = shown.maxX
        var top = shown.minY
        var bottom = shown.maxY
        if handle.movesLeft { left = min(max(left + dx, 0), right - 1) }
        if handle.movesRight { right = max(min(right + dx, size.width), left + 1) }
        if handle.movesTop { top = min(max(top + dy, 0), bottom - 1) }
        if handle.movesBottom { bottom = max(min(bottom + dy, size.height), top + 1) }
        if square, handle.isCorner {
            let roomX = handle.movesLeft ? shown.maxX : size.width - shown.minX
            let roomY = handle.movesTop ? shown.maxY : size.height - shown.minY
            let side = min(max(right - left, bottom - top), roomX, roomY)
            if handle.movesLeft { left = shown.maxX - side } else { right = shown.minX + side }
            if handle.movesTop { top = shown.maxY - side } else { bottom = shown.minY + side }
        }
        box = baseRect(ofShown: CGRect(x: left, y: top, width: right - left, height: bottom - top))
    }
}
