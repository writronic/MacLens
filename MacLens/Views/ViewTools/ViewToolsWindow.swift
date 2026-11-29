import AppKit
import Combine
import Foundation
import SwiftUI

struct ViewToolsWindow: ViewModifier {
    let context: ViewerContext

    func body(content: Content) -> some View {
        content.modifier(Hover(model: context.model)).modifier(Chrome(model: context.model, zoom: context.zoom, slideshow: context.slideshow))
            .modifier(Slot(background: BackgroundMessage(messages: context.messages, defaults: context.model.defaults)))
            .onAppear { [chain = context.chain, model = context.model, zoom = context.zoom] in
                chain.join(.viewTools) { action, repeated, _ in
                    Self.perform(action, repeated: repeated, model: model, zoom: zoom)
                }
            }
    }

    static func perform(_ action: Action, repeated: Bool, model: ViewerModel, zoom: ZoomModel) -> Bool? {
        if action == .flipVertical {
            guard model.hasPicture else { return false }
            if !repeated { model.flipVertically() }
            return true
        }
        if action == .resetZoomAndRotation {
            guard model.hasPicture else { return false }
            ViewTools.resetZoomAndRotation(model: model, zoom: zoom)
            return true
        }
        if action == .hideInterface {
            if !repeated { model.defaults.set(!ViewToolsOptions.interfaceHidden.read(model.defaults), forKey: ViewToolsOptions.interfaceHidden.key) }
            return true
        }
        if action == .toggleStatusBar {
            if !repeated { ViewTools.toggleStatusBar(in: model.defaults) }
            return true
        }
        if action == .nextBackground {
            if !repeated { PictureBackground.advance(in: .standard) }
            return true
        }
        return nil
    }

    static func hoverInputs(showsHoverBar: Bool, hasPicture: Bool, stepsShown: Bool, slideshowRuns: Bool, cropping: Bool) -> HoverModel.Inputs {
        HoverModel.Inputs(barEnabled: showsHoverBar && !slideshowRuns && !cropping, hasPicture: hasPicture, stepsShown: stepsShown)
    }

    static func stepsShown(layout: BarLayout, showsToolbar: Bool, showsStatusBar: Bool, interfaceHidden: Bool) -> Bool {
        layout.stepsShown(
            toolbarShows: InterfaceVisibility.toolbarShows(showsToolbar: showsToolbar, interfaceHidden: interfaceHidden),
            statusBarOn: StatusFacts.on(showsStatusBar: showsStatusBar, interfaceHidden: interfaceHidden)
        )
    }

    static func arrowShown(near: HoverSide?, showsEdgeArrows: Bool, hasPicture: Bool, steps: Bool, slideshowRuns: Bool, cropping: Bool) -> HoverSide? {
        HoverRules.arrow(near: near, enabled: showsEdgeArrows && !slideshowRuns && !cropping, hasPicture: hasPicture, steps: steps)
    }

    private struct Slot: ViewModifier {
        @StateObject private var background: BackgroundMessage

        init(background: @autoclosure @escaping () -> BackgroundMessage) {
            _background = StateObject(wrappedValue: background())
        }

        func body(content: Content) -> some View {
            _ = background
            return content
        }
    }

    private final class Holder {
        var visibility: InterfaceVisibility?
    }

    private struct Chrome: ViewModifier {
        @ObservedObject var model: ViewerModel
        let zoom: ZoomModel
        @ObservedObject var slideshow: SlideshowModel
        @AppStorage private var showsToolbar: Bool
        @AppStorage private var showsStatusBar: Bool
        @AppStorage private var interfaceHidden: Bool
        @AppStorage private var layout: BarLayout
        @AppStorage private var show: ToolbarShow
        @Environment(\.contactSheetShows) private var sheetShows
        @Environment(\.contactSheetFile) private var sheetFile
        @Environment(\.viewerGallery) private var gallery
        @Environment(\.viewerFind) private var find
        @Environment(\.archiveSteps) private var steps
        @EnvironmentObject private var edit: EditModel
        @State private var actions: FileActionsModel?
        @State private var clock: VideoBarModel?
        @State private var canZoomIn = false
        @State private var canZoomOut = false
        @State private var holder = Holder()
        @State private var fullScreen = false
        @StateObject private var feed = ToolbarFeed()
        @StateObject private var customizer: BarCustomizer

        init(model: ViewerModel, zoom: ZoomModel, slideshow: SlideshowModel) {
            self.model = model
            self.zoom = zoom
            self.slideshow = slideshow
            _showsToolbar = AppStorage(wrappedValue: ViewToolsOptions.showsToolbar.fallback, ViewToolsOptions.showsToolbar.key, store: model.defaults)
            _showsStatusBar = AppStorage(wrappedValue: ViewToolsOptions.showsStatusBar.fallback, ViewToolsOptions.showsStatusBar.key, store: model.defaults)
            _interfaceHidden = AppStorage(wrappedValue: ViewToolsOptions.interfaceHidden.fallback, ViewToolsOptions.interfaceHidden.key, store: model.defaults)
            _layout = AppStorage(wrappedValue: ViewToolsOptions.barLayout.fallback, ViewToolsOptions.barLayout.key, store: model.defaults)
            _show = AppStorage(wrappedValue: ViewToolsOptions.toolbarShow.fallback, ViewToolsOptions.toolbarShow.key, store: model.defaults)
            _customizer = StateObject(wrappedValue: BarCustomizer(defaults: model.defaults))
        }

        func body(content: Content) -> some View {
            let inputs = ViewerToolbar.Inputs(
                hasPicture: model.hasPicture, canZoomIn: canZoomIn, canZoomOut: canZoomOut, hasFiles: !model.files.isEmpty,
                flipped: model.orientation.flipped, cropping: model.isCropping, sheet: sheetShows,
                file: sheetFile.map { model.isWaiting($0) ? nil : $0 } ?? model.current
            )
            let tools = ToolsItems(model: model, zoom: zoom, gallery: gallery, edit: edit, actions: actions, find: find)
            let navigation = NavigationItems(model: model, steps: steps)
            let lift = customizer.lift.flatMap { $0.holds(in: layout) ? $0 : nil }
            let fed = ToolbarFeed.State(
                inputs: inputs, show: show, gallery: gallery, find: find, steps: steps, actions: actions, gap: ViewerToolbar.gap(lift, in: layout.top)
            )
            let drawn = StatusFacts.drawn(
                on: StatusFacts.on(showsStatusBar: showsStatusBar, interfaceHidden: interfaceHidden),
                hasContent: model.hasStatusContent, fullScreen: fullScreen, slideshowRuns: slideshow.isRunning
            )
            let bars = content
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if drawn {
                        StatusBar(
                            facts: model.statusFacts, tools: layout.bottom, show: show, inputs: inputs, model: model, zoom: zoom, slideshow: slideshow,
                            toolItems: tools, navigation: navigation, clock: clock, lift: lift
                        )
                    }
                }
            let toolbarred = Availability.viewerToolbar(
                bars, ViewerToolbar(layout: lift.map { layout.removing($0.from) } ?? layout, feed: feed, model: model, zoom: zoom, slideshow: slideshow, edit: edit)
            )
            return Availability.titleToolbar(toolbarred, field: TitleField(model: model))
                .onAppear {
                    feed.state = fed
                    model.messages.barHeight = drawn ? StatusFacts.height : 0
                }
                .onChange(of: fed) { feed.state = $0 }
                .onChange(of: drawn) { model.messages.barHeight = $0 ? StatusFacts.height : 0 }
                .onPreferenceChange(FileActionsKey.self) { actions = $0.model }
                .onPreferenceChange(VideoClockKey.self) { clock = $0.bar }
                .background(WindowAccess { attach($0) })
                .barMenus(defaults: model.defaults, customizer: customizer)
                .sheet(isPresented: $customizer.shows) {
                    CustomizeSheet(defaults: model.defaults, title: model.title, facts: CustomizeSheet.facts(model.statusFacts)) { customizer.close() }
                }
                .focusedSceneObject(customizer)
                .onReceive(zoom.$state.map(\.canZoomIn).removeDuplicates()) { canZoomIn = $0 }
                .onReceive(zoom.$state.map(\.canZoomOut).removeDuplicates()) { canZoomOut = $0 }
                .onChange(of: showsToolbar) { _ in refresh() }
                .onChange(of: interfaceHidden) { _ in refresh() }
                .onChange(of: show) { _ in refresh() }
        }

        private func attach(_ window: NSWindow) {
            if holder.visibility?.window !== window {
                let defaults = model.defaults
                let fullScreenBinding = $fullScreen
                holder.visibility = InterfaceVisibility(
                    window: window,
                    toolbarMoved: { defaults.set($0, forKey: ViewToolsOptions.showsToolbar.key) },
                    showMoved: { moved in
                        guard moved != .iconOnly || ViewToolsOptions.toolbarShow.read(defaults) != .textOnly else { return }
                        defaults.set(moved.rawValue, forKey: ViewToolsOptions.toolbarShow.key)
                    },
                    fullScreenMoved: { fullScreenBinding.wrappedValue = $0 }
                )
                fullScreen = window.styleMask.contains(.fullScreen)
            }
            refresh()
        }

        private func refresh() {
            holder.visibility?.update(show: show)
            holder.visibility?.update(showsToolbar: showsToolbar, interfaceHidden: interfaceHidden)
        }
    }

    private struct Hover: ViewModifier {
        @ObservedObject var model: ViewerModel
        @StateObject private var hover = HoverModel()
        @AppStorage private var showsToolbar: Bool
        @AppStorage private var showsStatusBar: Bool
        @AppStorage private var interfaceHidden: Bool
        @AppStorage private var layout: BarLayout
        @AppStorage private var showsEdgeArrows: Bool
        @AppStorage private var showsHoverBar: Bool
        @Environment(\.slideshowRuns) private var slideshowRuns
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        init(model: ViewerModel) {
            self.model = model
            let defaults = model.defaults
            _showsToolbar = AppStorage(wrappedValue: ViewToolsOptions.showsToolbar.fallback, ViewToolsOptions.showsToolbar.key, store: defaults)
            _showsStatusBar = AppStorage(wrappedValue: ViewToolsOptions.showsStatusBar.fallback, ViewToolsOptions.showsStatusBar.key, store: defaults)
            _interfaceHidden = AppStorage(wrappedValue: ViewToolsOptions.interfaceHidden.fallback, ViewToolsOptions.interfaceHidden.key, store: defaults)
            _layout = AppStorage(wrappedValue: ViewToolsOptions.barLayout.fallback, ViewToolsOptions.barLayout.key, store: defaults)
            _showsEdgeArrows = AppStorage(wrappedValue: ViewToolsOptions.showsEdgeArrows.fallback, ViewToolsOptions.showsEdgeArrows.key, store: defaults)
            _showsHoverBar = AppStorage(wrappedValue: ViewToolsOptions.showsHoverBar.fallback, ViewToolsOptions.showsHoverBar.key, store: defaults)
        }

        private var inputs: HoverModel.Inputs {
            ViewToolsWindow.hoverInputs(
                showsHoverBar: showsHoverBar, hasPicture: model.hasPicture,
                stepsShown: ViewToolsWindow.stepsShown(layout: layout, showsToolbar: showsToolbar, showsStatusBar: showsStatusBar, interfaceHidden: interfaceHidden),
                slideshowRuns: slideshowRuns, cropping: model.isCropping
            )
        }

        func body(content: Content) -> some View {
            content
                .onContinuousHover(coordinateSpace: CoordinateSpace.local) { phase in
                    switch phase {
                    case .active(let point): hover.move(to: point)
                    case .ended: hover.move(to: nil)
                    }
                }
                .overlay { controls }
                .onAppear { hover.update(inputs) }
                .onChange(of: inputs) { hover.update($0) }
                .onChange(of: hover.barShown) { model.messages.lift = ViewToolsMessage.lift(barShown: $0) }
        }

        private var controls: some View {
            let shown = ViewToolsWindow.arrowShown(
                near: hover.near, showsEdgeArrows: showsEdgeArrows, hasPicture: model.hasPicture || model.hasVideo,
                steps: model.files.count > 1 || model.pageCount > 1, slideshowRuns: slideshowRuns, cropping: model.isCropping
            )
            return GeometryReader { proxy in
                ZStack {
                    HStack {
                        EdgeArrow(side: .left, shown: shown == .left, model: model, hover: hover)
                        Spacer()
                        EdgeArrow(side: .right, shown: shown == .right, model: model, hover: hover)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    VStack {
                        Spacer()
                        HoverBar(model: model, layout: HoverBarLayout(areaWidth: proxy.size.width))
                            .onHover { hover.overBar($0) }
                            .opacity(hover.barShown ? 1 : 0)
                            .animation(Motion.animation(hover.barShown ? .easeOut(duration: 0.3) : .easeOut(duration: 0.45), reduced: reduceMotion), value: hover.barShown)
                            .allowsHitTesting(hover.barShown)
                            .accessibilityHidden(!hover.barShown)
                            .padding(.bottom, HoverBarLayout.lift)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .onAppear { hover.width = proxy.size.width }
                .onChange(of: proxy.size.width) { hover.width = $0 }
            }
        }
    }
}
