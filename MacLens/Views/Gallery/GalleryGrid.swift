import AppKit
import Foundation
import MacLensInterface
import SwiftUI

struct GalleryGrid: View {
    @ObservedObject var gallery: GalleryModel
    let viewer: ViewerModel
    let actions: FileActionsModel?
    @AppStorage private var side: Double
    @AppStorage private var spacing: Double
    @AppStorage private var shape: GalleryOptions.Shape
    @AppStorage private var showsHeader: Bool

    init(gallery: GalleryModel, viewer: ViewerModel, actions: FileActionsModel? = nil) {
        self.gallery = gallery
        self.viewer = viewer
        self.actions = actions
        let defaults = gallery.defaults
        _side = AppStorage(wrappedValue: GalleryOptions.galleryItemSize.fallback, GalleryOptions.galleryItemSize.key, store: defaults)
        _spacing = AppStorage(wrappedValue: GalleryOptions.gallerySpacing.fallback, GalleryOptions.gallerySpacing.key, store: defaults)
        _shape = AppStorage(wrappedValue: GalleryOptions.galleryShape.fallback, GalleryOptions.galleryShape.key, store: defaults)
        _showsHeader = AppStorage(wrappedValue: GalleryOptions.showsGalleryHeader.fallback, GalleryOptions.showsGalleryHeader.key, store: defaults)
    }

    private var options: GalleryCollection.Options {
        GalleryCollection.Options(
            shape: shape, side: GalleryOptions.galleryItemSize.checked(side).rounded(), spacing: GalleryOptions.gallerySpacing.checked(spacing)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                GalleryHeader(viewer: viewer, count: gallery.files.count, size: Binding(get: { side }, set: { side = $0.rounded() }))
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(height: 1)
            }
            Sheet(gallery: gallery, viewer: viewer, options: options, actions: actions)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    struct Sheet: NSViewRepresentable {
        let gallery: GalleryModel
        let viewer: ViewerModel
        let options: GalleryCollection.Options
        let actions: FileActionsModel?

        func makeNSView(context: Context) -> GalleryCollection {
            GalleryCollection(gallery: gallery, viewer: viewer, defaults: gallery.defaults, isGrid: true)
        }

        func updateNSView(_ view: GalleryCollection, context: Context) {
            view.actions = actions
            view.editor = context.environment.pictureEditor
            view.apply(options)
        }

        static func dismantleNSView(_ view: GalleryCollection, coordinator: ()) {
            view.leave()
        }
    }
}
