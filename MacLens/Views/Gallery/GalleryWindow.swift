import Foundation
import MacLensInterface
import SwiftUI

nonisolated enum ContactSheetFileKey: EnvironmentKey {
    static var defaultValue: URL? { nil }
}

nonisolated enum ViewerGalleryKey: EnvironmentKey {
    static var defaultValue: GalleryModel? { nil }
}

extension EnvironmentValues {
    var contactSheetFile: URL? {
        get { self[ContactSheetFileKey.self] }
        set { self[ContactSheetFileKey.self] = newValue }
    }

    var viewerGallery: GalleryModel? {
        get { self[ViewerGalleryKey.self] }
        set { self[ViewerGalleryKey.self] = newValue }
    }
}

struct GalleryWindow: ViewModifier {
    let context: ViewerContext
    @Environment(\.thumbnailLoader) private var loader
    @Environment(\.motionPhotoFinder) private var finder

    func body(content: Content) -> some View {
        content.modifier(Slot(viewer: context.model, windows: context.delegate.windows, chain: context.chain, slideshow: context.slideshow, gallery: GalleryModel(viewer: context.model, loader: loader, finder: finder)))
    }

    private struct Slot: ViewModifier {
        let viewer: ViewerModel
        let windows: ViewerWindows
        let chain: ActionChain
        let slideshow: SlideshowModel
        @StateObject private var gallery: GalleryModel
        @State private var actions: FileActionsModel?

        init(viewer: ViewerModel, windows: ViewerWindows, chain: ActionChain, slideshow: SlideshowModel, gallery: @autoclosure @escaping () -> GalleryModel) {
            self.viewer = viewer
            self.windows = windows
            self.chain = chain
            self.slideshow = slideshow
            _gallery = StateObject(wrappedValue: gallery())
        }

        func body(content: Content) -> some View {
            content
                .environment(\.contactSheetShows, gallery.showsContactSheet)
                .environment(\.contactSheetFile, gallery.sheetFile)
                .environment(\.viewerGallery, gallery)
                .onPreferenceChange(FileActionsKey.self) { actions = $0.model }
                .accessibilityHidden(gallery.showsContactSheet)
                .allowsHitTesting(!gallery.showsContactSheet)
                .modifier(GalleryBand(gallery: gallery, viewer: viewer, actions: actions, defaults: viewer.defaults))
                .onReceive(slideshow.$isRunning) { gallery.hidesForSlideshow = $0 }
                .onChange(of: gallery.sheetFile) { [actions] in actions?.lookUpTile($0) }
                .focusedSceneObject(gallery)
                .onAppear {
                    windows.strip(gallery, for: viewer)
                    viewer.stripThumbnail = { [weak gallery = gallery] in gallery?.stripImage(of: $0) }
                    chain.join(.gallery) { [gallery] action, _, _ in gallery.perform(action) }
                    chain.joinEscape(.gallery) { [gallery] in gallery.closeContactSheet() }
                }
        }
    }
}
