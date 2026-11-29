import SwiftUI

struct StripTarget {
    let windows: ViewerWindows
    let focused: ViewerModel?
    let gallery: GalleryModel?
    let fallback: Bool

    var viewer: ViewerModel? { focused ?? windows.mainViewer }
    var sheet: GalleryModel? { gallery ?? viewer.flatMap(windows.gallery(of:)) }
    var shows: Bool { viewer?.showsStrip ?? fallback }
    var hidden: Bool { !shows && sheet?.showsContactSheet != true }

    func hide() {
        viewer?.showsStrip = false
        sheet?.showContactSheet(false)
    }
}

struct ViewerCommands: Commands {
    let windows: ViewerWindows
    @FocusedObject private var menu: ViewerMenu?
    @FocusedObject private var zoomMenu: ZoomMenu?
    @AppStorage(ZoomOptions.fit.key) private var fit = ZoomOptions.fit.fallback
    @AppStorage(ZoomOptions.resetsOnPictureChange.key) private var resetsZoom = ZoomOptions.resetsOnPictureChange.fallback
    @FocusedObject private var gallery: GalleryModel?
    @AppStorage(GalleryOptions.showsThumbnails.key) private var showsThumbnails = GalleryOptions.showsThumbnails.fallback
    @AppStorage(GalleryOptions.galleryEdge.key) private var edge = GalleryOptions.galleryEdge.fallback
    @AppStorage(GalleryOptions.galleryItemSize.key) private var gridSize = GalleryOptions.galleryItemSize.fallback

    private var model: ViewerModel? { menu?.model }
    private var zoom: ZoomModel? { zoomMenu?.zoom }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { if let model { model.choose() } else { windows.choose() } }
                .shortcut(.open)
        }
        CommandGroup(before: .toolbar) {
            Toggle(isOn: Binding(get: { strips.hidden }, set: { if $0 { strips.hide() } })) {
                if edge == .left { Text("Hide Sidebar", tableName: "Gallery") } else { Text("Hide Thumbnails", tableName: "Gallery") }
            }
            .shortcut(.hideSidebar)
            .disabled(strips.viewer == nil)
            Toggle(isOn: Binding(get: { strips.shows }, set: { strips.viewer?.showsStrip = $0 })) {
                Text("Thumbnails", tableName: "Gallery")
            }
                .shortcut(.thumbnails)
                .disabled(strips.viewer == nil)
            Toggle(isOn: Binding(get: { gallery?.showsContactSheet ?? false }, set: { gallery?.showContactSheet($0) })) {
                Text("Contact Sheet", tableName: "Settings")
            }
            .shortcut(.contactSheet)
            .disabled(gallery?.isShown != true)
            Divider()
            Button { zoom?.actualSize() } label: { Text("Actual Size", tableName: "Zoom") }
                .shortcut(.actualSize)
                .disabled(zoomMenu?.state.hasPicture != true || zoomMenu?.state.isFrozen == true)
            Toggle(isOn: chosen(.window)) { Text("Zoom to Fit", tableName: "Zoom") }
                .shortcut(.zoomToFit)
                .disabled(fitDisabled)
            Button { zoomIn() } label: { Text("Zoom In", tableName: "Zoom") }
                .shortcut(.zoomIn)
                .disabled(gridShows ? gridSize >= GalleryModel.gridSizes.upperBound : zoomMenu?.state.canZoomIn != true || zoomMenu?.state.isFrozen == true)
            Button { zoomOut() } label: { Text("Zoom Out", tableName: "Zoom") }
                .shortcut(.zoomOut)
                .disabled(gridShows ? gridSize <= GalleryModel.gridSizes.lowerBound : zoomMenu?.state.canZoomOut != true || zoomMenu?.state.isFrozen == true)
            Button { zoom?.zoomToPercent() } label: { Text("Zoom to Percent…", tableName: "Zoom") }
                .shortcut(.zoomToPercent)
                .disabled(fitDisabled || gridShows)
            Toggle(isOn: chosen(.width)) { Text("Fit Width", tableName: "Zoom") }
                .shortcut(.fitWidth)
                .disabled(fitDisabled)
            Toggle(isOn: chosen(.height)) { Text("Fit Height", tableName: "Zoom") }
                .shortcut(.fitHeight)
                .disabled(fitDisabled)
            Toggle(isOn: chosen(.fill)) { Text("Fill Window", tableName: "Zoom") }
                .shortcut(.fillWindow)
                .disabled(fitDisabled)
            Toggle(isOn: Binding(get: { !resetsZoom }, set: { resetsZoom = !$0 })) { Text("Keep Zoom", tableName: "Zoom") }
            Divider()
        }
    }

    private var strips: StripTarget { StripTarget(windows: windows, focused: model, gallery: gallery, fallback: showsThumbnails) }

    private var gridShows: Bool { gallery?.showsContactSheet == true }

    private var fitDisabled: Bool { zoomMenu?.state.hasPicture != true || zoomMenu?.state.isFrozen == true }

    private func chosen(_ mode: FitMode) -> Binding<Bool> {
        Binding(get: { fit == mode }, set: { _ in zoom?.choose(mode) })
    }

    private func zoomIn() {
        if let gallery, gallery.showsContactSheet { gallery.stepItemSize(by: 10) } else { zoom?.zoomIn() }
    }

    private func zoomOut() {
        if let gallery, gallery.showsContactSheet { gallery.stepItemSize(by: -10) } else { zoom?.zoomOut() }
    }
}
