import Combine
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

final class ViewerMenu: ObservableObject {
    struct State: Equatable {
        var hasPicture: Bool
        var isCropping: Bool
        var orientation: Orientation
        var canGoBack: Bool
        var canGoForward: Bool
        var canJump: Bool
        var canStep: Bool
        var canStepArchive: Bool
        var canRandomItem: Bool
        var canGoToItem: Bool
        var canSort: Bool
        var inArchive: Bool
        var includesSubfolders: Bool
        var order: FolderOrder
        var showsStrip: Bool?
        var sideBySide: Bool
        var partnerShows: Bool
        var isUntitled: Bool
        var fileType: UTType?
        var onePage: Bool
        var animated: Bool
        var complete: Bool
        var vector: Bool
        var showsToolbar: Bool
        var showsStatusBar: Bool

        init(_ model: ViewerModel) {
            hasPicture = model.hasPicture
            isCropping = model.isCropping
            orientation = model.orientation
            canGoBack = model.canGoBack
            canGoForward = model.canGoForward
            canJump = model.canJump
            canStep = model.canStep
            canStepArchive = model.canStepArchive
            canRandomItem = model.canRandomItem
            canGoToItem = model.canGoToItem
            canSort = model.canSort
            inArchive = model.inArchive
            includesSubfolders = model.includesSubfolders
            order = model.order
            showsStrip = model.windows.showsStrip
            sideBySide = model.windows.sideBySide
            partnerShows = model.windows.partner != nil
            isUntitled = model.isUntitled
            fileType = model.current.flatMap { UTType(filenameExtension: $0.pathExtension) }
            onePage = model.pageCount == 1
            animated = model.edit.animated
            showsToolbar = ViewToolsOptions.showsToolbar.read(model.defaults)
            showsStatusBar = ViewToolsOptions.showsStatusBar.read(model.defaults)
            if case .picture(let decoded, _) = model.content {
                complete = decoded.isComplete
                vector = decoded.isVector
            } else {
                complete = false
                vector = false
            }
        }
    }

    @Published private(set) var state: State
    private(set) weak var model: ViewerModel?
    private(set) var refreshing: Task<Void, Never>?
    private var watching: [AnyCancellable] = []

    init(model: ViewerModel) {
        self.model = model
        state = State(model)
        watching = [
            model.objectWillChange.sink { [weak self] _ in self?.schedule() },
            model.defaults.changes { [weak self] in self?.schedule() },
        ]
    }

    private func schedule() {
        guard refreshing == nil else { return }
        refreshing = Task { [weak self] in self?.refresh() }
    }

    private func refresh() {
        refreshing = nil
        guard let model else { return }
        let next = State(model)
        if next != state { state = next }
    }
}

final class ZoomMenu: ObservableObject {
    struct State: Equatable {
        var hasPicture: Bool
        var canZoomIn: Bool
        var canZoomOut: Bool
        var isFrozen: Bool

        init(_ zoom: ZoomModel) {
            hasPicture = zoom.state.hasPicture
            canZoomIn = zoom.state.canZoomIn
            canZoomOut = zoom.state.canZoomOut
            isFrozen = zoom.isFrozen
        }
    }

    @Published private(set) var state: State
    private(set) weak var zoom: ZoomModel?

    init(zoom: ZoomModel) {
        self.zoom = zoom
        state = State(zoom)
    }

    func refresh() {
        guard let zoom else { return }
        let next = State(zoom)
        if next != state { state = next }
    }
}
