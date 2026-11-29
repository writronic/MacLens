import AppKit
import Combine
import Foundation
import MacLensInterface
import SwiftUI

struct GalleryStrip: NSViewRepresentable {
    let gallery: GalleryModel
    let viewer: ViewerModel
    let options: GalleryCollection.Options
    let actions: FileActionsModel?
    let defaults: UserDefaults

    func makeNSView(context: Context) -> GalleryCollection {
        GalleryCollection(gallery: gallery, viewer: viewer, defaults: defaults)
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

struct GalleryBand: ViewModifier {
    @ObservedObject var gallery: GalleryModel
    let viewer: ViewerModel
    let actions: FileActionsModel?
    let defaults: UserDefaults
    @AppStorage private var shows: Bool
    @State private var showsHere: Bool?
    @State private var ideal: CGFloat
    @AppStorage private var badges: Bool
    @AppStorage private var edge: GalleryOptions.Edge
    @AppStorage private var shape: GalleryOptions.Shape
    @AppStorage private var side: Double
    @AppStorage private var spacing: Double
    @AppStorage private var interfaceHidden: Bool

    init(gallery: GalleryModel, viewer: ViewerModel, actions: FileActionsModel? = nil, defaults: UserDefaults = .standard) {
        self.gallery = gallery
        self.viewer = viewer
        self.actions = actions
        self.defaults = defaults
        _shows = AppStorage(wrappedValue: GalleryOptions.showsThumbnails.fallback, GalleryOptions.showsThumbnails.key, store: defaults)
        _ideal = State(initialValue: GalleryOptions.sidebarWidth.read(defaults))
        _badges = AppStorage(wrappedValue: GalleryOptions.showsMotionBadges.fallback, GalleryOptions.showsMotionBadges.key, store: defaults)
        _edge = AppStorage(wrappedValue: GalleryOptions.galleryEdge.fallback, GalleryOptions.galleryEdge.key, store: defaults)
        _shape = AppStorage(wrappedValue: GalleryOptions.stripShape.fallback, GalleryOptions.stripShape.key, store: defaults)
        _side = AppStorage(wrappedValue: GalleryOptions.stripItemSize.fallback, GalleryOptions.stripItemSize.key, store: defaults)
        _spacing = AppStorage(wrappedValue: GalleryOptions.stripSpacing.fallback, GalleryOptions.stripSpacing.key, store: defaults)
        _interfaceHidden = AppStorage(wrappedValue: ViewToolsOptions.interfaceHidden.fallback, ViewToolsOptions.interfaceHidden.key, store: defaults)
    }

    static func band(for side: Double) -> CGFloat {
        GalleryOptions.stripItemSize.checked(side).rounded() + 2 * GalleryCollection.inset + 1
    }

    static func sidebarShows(edge: GalleryOptions.Edge, shows: Bool, shown: Bool, sheet: Bool, hidden: Bool) -> Bool {
        edge == .left && shows && shown && !sheet && !hidden
    }

    static func sidebarShows(gallery: GalleryModel, viewer: ViewerModel, defaults: UserDefaults) -> Bool {
        sidebarShows(
            edge: GalleryOptions.galleryEdge.read(defaults), shows: viewer.windows.showsStrip ?? GalleryOptions.showsThumbnails.read(defaults),
            shown: gallery.isShown, sheet: gallery.showsContactSheet, hidden: ViewToolsOptions.interfaceHidden.read(defaults)
        )
    }

    static func chosen(_ visibility: NavigationSplitViewVisibility, wasShowing: Bool, edge: GalleryOptions.Edge, viewer: ViewerModel, defaults: UserDefaults) {
        if visibility == .detailOnly {
            if wasShowing { viewer.showsStrip = false }
            return
        }
        guard !wasShowing else { return }
        if edge != .left { defaults.set(GalleryOptions.Edge.left.rawValue, forKey: GalleryOptions.galleryEdge.key) }
        viewer.showsStrip = true
    }

    private var visible: Bool { (showsHere ?? shows) && gallery.isShown && !interfaceHidden }

    private var bandShows: Bool { edge != .left && visible }

    private var sidebarShows: Bool {
        Self.sidebarShows(edge: edge, shows: showsHere ?? shows, shown: gallery.isShown, sheet: gallery.showsContactSheet, hidden: interfaceHidden)
    }

    private var active: Bool { (edge == .left ? sidebarShows : visible) || gallery.showsContactSheet }

    private var columns: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { [gallery, viewer, defaults] in Self.sidebarShows(gallery: gallery, viewer: viewer, defaults: defaults) ? .all : .detailOnly },
            set: { [gallery, viewer, defaults] visibility in
                let wasShowing = Self.sidebarShows(gallery: gallery, viewer: viewer, defaults: defaults)
                Self.chosen(visibility, wasShowing: wasShowing, edge: GalleryOptions.galleryEdge.read(defaults), viewer: viewer, defaults: defaults)
            }
        )
    }

    private var options: GalleryCollection.Options {
        GalleryCollection.Options(
            edge: edge, shape: shape, side: GalleryOptions.stripItemSize.checked(side).rounded(), spacing: GalleryOptions.stripSpacing.checked(spacing)
        )
    }

    private var stripEdge: SwiftUI.Edge { edge == .top ? .top : .bottom }

    private var lineEdge: SwiftUI.Edge { edge == .top ? .bottom : .top }

    private static func alignment(of edge: SwiftUI.Edge) -> Alignment { edge == .top ? .top : .bottom }

    func body(content: Content) -> some View {
        let band = Self.band(for: side)
        let sidebar = sidebarShows
        NavigationSplitView(columnVisibility: columns) {
            ZStack {
                if sidebar {
                    GalleryStrip(gallery: gallery, viewer: viewer, options: options, actions: actions, defaults: defaults)
                }
            }
            .navigationSplitViewColumnWidth(
                min: GalleryOptions.sidebarWidths.lowerBound, ideal: ideal, max: GalleryOptions.sidebarWidths.upperBound
            )
        } detail: {
            content
                .padding(Edge.Set(stripEdge), bandShows ? band : 0)
                .overlay(alignment: Self.alignment(of: stripEdge)) {
                    if bandShows && !gallery.showsContactSheet {
                        GalleryStrip(gallery: gallery, viewer: viewer, options: options, actions: actions, defaults: defaults)
                            .padding(Edge.Set(lineEdge), 1)
                            .overlay(alignment: Self.alignment(of: lineEdge)) {
                                Rectangle()
                                    .fill(Color(nsColor: .separatorColor))
                                    .frame(height: 1)
                            }
                            .overlay(alignment: Self.alignment(of: lineEdge)) {
                                StripEdgeHandle(edge: edge, defaults: defaults)
                                    .frame(height: StripEdgeHandle.thickness)
                            }
                            .frame(height: band)
                    }
                }
                .overlay {
                    if gallery.showsContactSheet { GalleryGrid(gallery: gallery, viewer: viewer, actions: actions) }
                }
        }
        .onAppear {
            gallery.isActive = active
            gallery.showsBadges = badges
        }
        .onReceive(viewer.$windows.map(\.showsStrip).removeDuplicates()) { showsHere = $0 }
        .onChange(of: active) { gallery.isActive = $0 }
        .onChange(of: badges) { gallery.showsBadges = $0 }
    }
}
