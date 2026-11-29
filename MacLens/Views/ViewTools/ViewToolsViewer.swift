import Foundation

extension ViewerModel {
    func rotateRight() { rotate(to: orientation.rotatedRight(), named: String(localized: "Rotate Right", table: "ViewTools")) }

    func rotateLeft() { rotate(to: orientation.rotatedLeft(), named: String(localized: "Rotate Left", table: "ViewTools")) }

    func turn(to degrees: Int) { rotate(to: orientation.turned(to: degrees), named: String(localized: "Rotation", table: "ViewTools")) }

    func flip() {
        guard hasPicture, !isCropping else { return }
        fileActions.transforms.register(back: orientation, named: String(localized: "Flip Horizontal", table: "ViewTools"), on: self)
        orientation = orientation.flippedOver()
        messages.show(ViewToolsMessage.flipped(orientation.flipped))
    }

    func flipVertically() {
        guard hasPicture, !isCropping else { return }
        fileActions.transforms.register(back: orientation, named: String(localized: "Flip Vertical", table: "ViewTools"), on: self)
        orientation = orientation.flippedVertically()
        messages.show(ViewToolsMessage.flippedVertically)
    }

    private func rotate(to turned: Orientation, named name: String) {
        guard hasPicture, !isCropping, turned != orientation else { return }
        fileActions.transforms.register(back: orientation, named: name, on: self)
        orientation = turned
        messages.show(ViewToolsMessage.rotated(turned.degrees))
    }

    func resetRotation() { if hasPicture, !isCropping { orientation = orientation.upright } }

    func resetOrientation() {
        fileActions.transforms.drop()
        if ZoomOptions.resetsOnPictureChange.read(defaults), orientation != Orientation() { orientation = Orientation() }
    }
}
