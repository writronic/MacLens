import Combine
import Foundation

final class FileMenu: ObservableObject {
    struct State: Equatable {
        var hasShown: Bool
        var hasFileOnDisk: Bool
        var changesFile: Bool
        var hasPicture: Bool
        var canCopyBase64: Bool
        var hasDocument: Bool
        var documentPinned: Bool
        var pinned: [URL]
        var isDownloading: Bool
        var favoriteFolder: URL?

        init(_ actions: FileActionsModel) {
            let document = actions.viewer.documentURL
            let list = actions.recents.list
            hasShown = actions.shown != nil
            hasFileOnDisk = actions.fileOnDisk != nil
            changesFile = actions.changesFile
            hasPicture = actions.hasPicture
            canCopyBase64 = actions.canCopyBase64
            hasDocument = document != nil
            documentPinned = document.map(list.isPinned) ?? false
            pinned = list.pinned.map(\.url)
            isDownloading = actions.isDownloading
            favoriteFolder = actions.favoriteFolder
        }
    }

    @Published private(set) var state: State
    private(set) weak var actions: FileActionsModel?
    private(set) var refreshing: Task<Void, Never>?
    private var watching: AnyCancellable?

    init(actions: FileActionsModel) {
        self.actions = actions
        state = State(actions)
        watching = Publishers.Merge3(actions.objectWillChange, actions.viewer.objectWillChange, actions.recents.objectWillChange)
            .sink { [weak self] _ in self?.schedule() }
    }

    private func schedule() {
        guard refreshing == nil else { return }
        refreshing = Task { [weak self] in self?.refresh() }
    }

    private func refresh() {
        refreshing = nil
        guard let actions else { return }
        let next = State(actions)
        if next != state { state = next }
    }
}
