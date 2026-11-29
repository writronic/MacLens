import Combine
import Foundation
import SwiftUI

struct ViewerToolbar: ToolbarContent {
    nonisolated enum Item: String, CaseIterable, Sendable {
        case open, zoomOut, zoomIn, actualSize, zoomToFit, previous, next, rotateLeft, rotateRight, flipHorizontal, tools, navigation, quickSettings, share
    }

    struct Inputs: Equatable {
        var hasPicture = false
        var canZoomIn = false
        var canZoomOut = false
        var hasFiles = false
        var flipped = false
        var cropping = false
        var sheet = false
        var file: URL?

        func enables(_ item: Item) -> Bool {
            switch item {
            case .open, .tools, .navigation, .quickSettings: true
            case .zoomIn: canZoomIn
            case .zoomOut: canZoomOut
            case .actualSize, .zoomToFit: hasPicture
            case .rotateLeft, .rotateRight, .flipHorizontal: hasPicture && !cropping && !sheet
            case .previous, .next: hasFiles && !cropping
            case .share: file != nil
            }
        }
    }

    struct Gap: Equatable {
        let item: Item
        let edges: Edge.Set
        let width: CGFloat
    }

    static let landing: CGFloat = 34

    static func gap(_ lift: BarLift?, in top: [BarTool]) -> Gap? {
        guard let lift, let gap = lift.gap, gap.bar == .top else { return nil }
        let width = lift.tool.isSpace ? StatusBar.space : lift.width ?? (lift.tool == .previousNext ? 2 * landing : landing)
        let kept = top.indices.filter { BarSlot(bar: .top, index: $0) != lift.from }
        if let before = kept.last(where: { $0 < gap.index }), let item = top[before].items.last { return Gap(item: item, edges: .trailing, width: width) }
        if let after = kept.first(where: { $0 >= gap.index }), let item = top[after].items.first { return Gap(item: item, edges: .leading, width: width) }
        return nil
    }

    static func run(_ item: Item, model: ViewerModel, zoom: ZoomModel) {
        switch item {
        case .open: model.choose()
        case .zoomOut: zoom.zoomOut()
        case .zoomIn: zoom.zoomIn()
        case .actualSize: zoom.actualSize()
        case .zoomToFit: zoom.zoomToFit()
        case .previous: model.previous()
        case .next: model.next()
        case .rotateLeft: model.rotateLeft()
        case .rotateRight: model.rotateRight()
        case .flipHorizontal: model.flip()
        case .tools, .navigation, .quickSettings, .share: break
        }
    }

    let layout: BarLayout
    let feed: ToolbarFeed
    let model: ViewerModel
    let zoom: ZoomModel
    let slideshow: SlideshowModel
    let edit: EditModel

    var body: some ToolbarContent {
        ForEach(layout.toolbarEntries) { entry in
            ToolbarItem(id: entry.id) { cell(entry) }
        }
    }

    @ViewBuilder fileprivate func cell(_ entry: ToolbarEntry) -> some View {
        switch entry {
        case .item(let item): FedTool(item: item, feed: feed, model: model, zoom: zoom, slideshow: slideshow, edit: edit)
        case .space: Color.clear.frame(width: StatusBar.space, height: StatusBar.space).accessibilityHidden(true)
        case .flexibleSpace: Spacer()
        }
    }
}

@available(macOS 26, *)
struct SpacedViewerToolbar: ToolbarContent {
    let bar: ViewerToolbar

    var body: some ToolbarContent {
        ForEach(bar.layout.toolbarEntries) { entry in
            switch entry {
            case .item: ToolbarItem(id: entry.id) { bar.cell(entry) }
            case .space: ToolbarSpacer(.fixed)
            case .flexibleSpace: ToolbarSpacer(.flexible)
            }
        }
    }
}

final class ToolbarFeed: ObservableObject {
    struct State: Equatable {
        var inputs = ViewerToolbar.Inputs()
        var show = ViewToolsOptions.toolbarShow.fallback
        var gallery: GalleryModel?
        var find: FindModel?
        var steps: ArchiveSteps?
        var actions: FileActionsModel?
        var gap: ViewerToolbar.Gap?

        static func == (left: State, right: State) -> Bool {
            left.inputs == right.inputs && left.show == right.show && left.gallery === right.gallery && left.find === right.find
                && left.steps === right.steps && left.actions === right.actions && left.gap == right.gap
        }
    }

    @Published var state = State()
}

private struct FedTool: View {
    let item: ViewerToolbar.Item
    @ObservedObject var feed: ToolbarFeed
    @ObservedObject var model: ViewerModel
    let zoom: ZoomModel
    @ObservedObject var slideshow: SlideshowModel
    @ObservedObject var edit: EditModel

    var body: some View {
        let state = feed.state
        let gap = state.gap?.item == item ? state.gap : nil
        ToolView(
            item: item, show: state.show, inputs: state.inputs, model: model, zoom: zoom, slideshow: slideshow,
            tools: ToolsItems(model: model, zoom: zoom, gallery: state.gallery, edit: edit, actions: state.actions, find: state.find),
            navigation: NavigationItems(model: model, steps: state.steps)
        )
        .padding(gap?.edges ?? [], gap?.width ?? 0)
    }
}

struct QuickSettingsItems: View {
    @AppStorage(ViewToolsOptions.clicksStepPictures.key) private var clicksStep = ViewToolsOptions.clicksStepPictures.fallback
    @AppStorage(ViewToolsOptions.escLeavesFullScreen.key) private var escLeaves = ViewToolsOptions.escLeavesFullScreen.fallback

    var body: some View {
        BackgroundItems()
        Divider()
        Toggle(isOn: $clicksStep) { Text("Step by Clicking Picture Halves", tableName: "ViewTools") }
        Toggle(isOn: $escLeaves) { Text("Leave Full Screen with Esc", tableName: "ViewTools") }
        Divider()
        Button { MacLensApp.settings.show() } label: { Text("Settings…", tableName: "Settings") }
            .shortcut(.settings)
    }
}
