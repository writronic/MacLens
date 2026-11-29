import CoreGraphics

nonisolated struct PrintLayout: Equatable, Sendable {
    let picture: CGSize
    let dpi: CGSize?
    let scale: PrintChoices.Scale

    static func points(millimetres: Double) -> CGFloat {
        millimetres * 72 / 25.4
    }

    static func printable(on paper: CGSize, top: Double, bottom: Double, left: Double, right: Double) -> CGRect {
        let (top, bottom, left, right) = (points(millimetres: top), points(millimetres: bottom), points(millimetres: left), points(millimetres: right))
        return CGRect(x: left, y: bottom, width: max(0, paper.width - left - right), height: max(0, paper.height - top - bottom))
    }

    func drawRect(in printable: CGRect, scaling: CGFloat = 1) -> CGRect {
        let size = size(in: printable.size)
        let width = size.width * scaling
        let height = size.height * scaling
        return CGRect(x: printable.midX - width / 2, y: printable.midY - height / 2, width: width, height: height)
    }

    private func size(in room: CGSize) -> CGSize {
        switch scale {
        case .printEntireImage: return Self.resized(picture, to: room, filling: false)
        case .fillEntirePaper: return Self.resized(picture, to: room, filling: true)
        case .stretchToFillPage: return room
        case .actualSize:
            let actual = CGSize(width: picture.width * 72 / Self.side(dpi?.width), height: picture.height * 72 / Self.side(dpi?.height))
            return actual.width > room.width || actual.height > room.height ? Self.resized(actual, to: room, filling: false) : actual
        }
    }

    private static func side(_ dpi: CGFloat?) -> CGFloat {
        guard let dpi, dpi > 0 else { return 72 }
        return dpi
    }

    private static func resized(_ size: CGSize, to room: CGSize, filling: Bool) -> CGSize {
        let widthLeads = (size.width * room.height >= size.height * room.width) != filling
        return widthLeads
            ? CGSize(width: room.width, height: room.width * size.height / size.width)
            : CGSize(width: room.height * size.width / size.height, height: room.height)
    }
}
