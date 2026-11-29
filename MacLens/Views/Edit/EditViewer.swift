import CoreGraphics
import Foundation
import MacLensInterface

struct EditViewerState {
    var edited: String?
    var animated = false
    var isCropping = false
    var render: DecodedImage?
    var renderDetail: CGImage?
    var asksLeave: (@MainActor (@escaping @MainActor () -> Void) -> Bool)?
    var asksLeaveReplacing: (@MainActor (@escaping @MainActor () -> Void) -> Bool)?
    var asksLeaveClosing: (@MainActor (@escaping @MainActor () -> Void) -> Bool)?
    var turnsUnsaved: (@MainActor () -> Bool)?
    var asksLeaveWithCancel: (@MainActor (@escaping @MainActor () -> Void, @escaping @MainActor () -> Void) -> Bool)?
    var fullDetailRender: (@MainActor @Sendable () async throws -> CGImage)?
    var writing: (@MainActor () -> Task<Void, Never>?)?
}

extension ViewerModel {
    var isCropping: Bool { edit.isCropping }

    func setCropping(_ cropping: Bool) {
        if cropping != edit.isCropping { edit.isCropping = cropping }
    }

    func restore(_ orientation: Orientation) {
        if orientation != self.orientation { self.orientation = orientation }
    }

    func setAnimated(_ animated: Bool) {
        if animated != edit.animated { edit.animated = animated }
    }

    func setEdited(_ word: String?) {
        edit.edited = word
        retitle()
    }

    func asksToLeave(_ move: @escaping @MainActor () -> Void) -> Bool {
        edit.asksLeave?(move) ?? false
    }

    func asksToLeaveForNewestOpen(_ move: @escaping @MainActor () -> Void) -> Bool {
        edit.asksLeaveReplacing?(move) ?? asksToLeave(move)
    }

    func asksToLeaveForClose(_ move: @escaping @MainActor () -> Void) -> Bool {
        edit.asksLeaveClosing?(move) ?? asksToLeave(move)
    }

    var turnsUnsaved: Bool { edit.turnsUnsaved?() ?? false }

    func editedRender(of url: URL) -> (@MainActor @Sendable () async throws -> CGImage)? {
        guard edit.edited != nil || isCropping, current?.standardizedFileURL.path == url.standardizedFileURL.path else { return nil }
        return edit.fullDetailRender
    }
}
