import AppKit
import Foundation
import MacLensInterface

extension FileActionsModel {
    static let sendToField: @MainActor (Selector) -> Bool = { NSApp.sendAction($0, to: nil, from: nil) }

    private static func standard(
        _ selector: Selector, in actions: FileActionsModel?, send: @MainActor (Selector) -> Bool = sendToField,
        otherwise: (FileActionsModel) -> Void
    ) {
        guard let actions else {
            if !send(selector) { NSSound.beep() }
            return
        }
        guard TextFocus.isEditing(actions.keyWindow()) else { return otherwise(actions) }
        if !actions.send(selector) { actions.beep() }
    }

    static func cut(in actions: FileActionsModel?, send: @MainActor (Selector) -> Bool = sendToField) {
        standard(#selector(NSText.cut(_:)), in: actions, send: send) { $0.beep() }
    }

    static func copy(in actions: FileActionsModel?, tile: URL? = nil, send: @MainActor (Selector) -> Bool = sendToField) {
        standard(#selector(NSText.copy(_:)), in: actions, send: send) { $0.copyShown(tile) }
    }

    static func paste(in actions: FileActionsModel?, send: @MainActor (Selector) -> Bool = sendToField) {
        standard(#selector(NSText.paste(_:)), in: actions, send: send) { $0.paste() }
    }

    static func delete(in actions: FileActionsModel?, send: @MainActor (Selector) -> Bool = sendToField) {
        standard(#selector(NSText.delete(_:)), in: actions, send: send) { $0.beep() }
    }

    static func selectAll(in actions: FileActionsModel?, send: @MainActor (Selector) -> Bool = sendToField) {
        standard(#selector(NSText.selectAll(_:)), in: actions, send: send) { $0.beep() }
    }

    private var otherWindowHoldsSelection: Bool {
        guard let key = keyWindow(), key !== window, let responder = key.firstResponder else { return false }
        return ((responder as AnyObject).accessibilitySelectedText?() ?? nil)?.isEmpty == false
    }

    func copyShown(_ tile: URL? = nil) {
        if otherWindowHoldsSelection {
            if !send(#selector(NSText.copy(_:))) { beep() }
            return
        }
        if tile == nil, LiveTextOverlay.copySelection(in: keyWindow(), { text in clip { [Self.item(text, .string)] } }) { return }
        guard let file = tile ?? shown else { return beep() }
        copy(file)
    }

    func copy(_ url: URL) { copyPicture(of: url, withFile: !viewer.isUntitled && !viewer.inArchive && viewer.editedRender(of: url) == nil) }

    func copyImage(_ url: URL) { copyPicture(of: url, withFile: false) }

    func copyPathname(_ file: URL? = nil) {
        guard let url = file ?? viewer.documentURL else { return beep() }
        let path = url.path(percentEncoded: false)
        clip { [Self.item(path, .string)] }
    }

    var canCopyBase64: Bool { canCopyBase64(of: shown) }

    func canCopyBase64(of file: URL?) -> Bool {
        guard let file else { return false }
        return !viewer.lister.isVideo(file)
    }

    func copyBase64(_ url: URL) {
        guard !viewer.lister.isVideo(url) else { return beep() }
        let files = files
        clip {
            guard let text = try? await Self.base64(of: url, files) else { return nil }
            return [Self.item(text, .string)]
        }
    }

    func pictureSource(of url: URL) -> (@Sendable () async throws -> Data)? {
        if viewer.lister.isVideo(url) { return nil }
        if let render = viewer.editedRender(of: url) {
            return { try await Self.tiff(of: try await render(), turned: Orientation()) }
        }
        var request = ImageRequest(url: url)
        var orientation = Orientation()
        if url == shown {
            guard case .picture(_, let shownRequest) = viewer.content, shownRequest.url == url else { return nil }
            request = ImageRequest(url: url, page: shownRequest.page)
            orientation = viewer.orientation
        }
        let loader = loader
        return { [request, orientation] in try await Self.tiff(of: request, turned: orientation, loader) }
    }

    private func copyPicture(of url: URL, withFile: Bool) {
        let source = pictureSource(of: url)
        clip {
            let item = NSPasteboardItem()
            if withFile { item.setString(url.absoluteString, forType: .fileURL) }
            if let source {
                guard let tiff = try? await source() else { return nil }
                item.setData(tiff, forType: .tiff)
            } else if !withFile {
                return nil
            }
            return [item]
        }
    }

    private static func item(_ text: String, _ type: NSPasteboard.PasteboardType) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(text, forType: type)
        return item
    }

    @concurrent nonisolated static func tiff(of request: ImageRequest, turned orientation: Orientation, _ loader: any ImageLoading) async throws -> Data {
        try await tiff(of: try await loader.load(request).image, turned: orientation)
    }

    @concurrent nonisolated static func tiff(of picture: CGImage, turned orientation: Orientation) async throws -> Data {
        guard let image = OrientedImage.render(picture, orientation),
              let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation else { throw MacLensError.cannotOpen }
        return tiff
    }

    @concurrent nonisolated static func base64(of url: URL, _ files: any FileOperating) async throws -> String {
        try await files.contents(of: url).base64EncodedString()
    }
}
