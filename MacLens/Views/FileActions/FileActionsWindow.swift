import AppKit
import Foundation
import MacLensInterface
import SwiftUI
import UniformTypeIdentifiers

struct FileActionsWindow: ViewModifier {
    let context: ViewerContext
    @Environment(\.fileOperations) private var files
    @Environment(\.downloader) private var downloader
    @Environment(\.imageCache) private var images
    @EnvironmentObject private var recents: RecentsModel

    func body(content: Content) -> some View {
        content.modifier(Slot(context: context, actions: FileActionsModel(viewer: context.model, files: files, downloader: downloader, loader: images, recents: recents)))
    }

    private struct Slot: ViewModifier {
        let context: ViewerContext
        @StateObject private var actions: FileActionsModel
        @Environment(\.contactSheetFile) private var tile

        init(context: ViewerContext, actions: @autoclosure @escaping () -> FileActionsModel) {
            self.context = context
            _actions = StateObject(wrappedValue: actions())
        }

        func body(content: Content) -> some View {
            content
                .background(WindowAccess { [actions] in actions.window = $0 })
                .exportsItemProviders(
                    [.fileURL, .url, .image],
                    onExport: { [actions, tile] in actions.exported(tile: tile) },
                    onEdit: { [actions] providers in actions.importPhoto(from: providers) }
                )
                .focusedSceneObject(actions.menu)
                .environmentObject(actions)
                .preference(key: FileActionsKey.self, value: FileActionsHandle(model: actions))
                .onAppear { [context, actions] in
                    context.delegate.actions.add(actions)
                    context.chain.join(.fileActions) { action, repeated, _ in actions.perform(action, repeated: repeated) }
                    context.zoom.pictureMenu = { [weak actions] file in actions.map { PictureMenu.menu(for: file, actions: $0) } }
                    context.zoom.fileDrag = { DragPolicy.startFileDrag(on: $0, after: $1) }
                }
        }
    }
}

extension FileActionsModel {
    func exported(tile: URL?) -> [NSItemProvider] { shownFile(tile: tile).map { [NSItemProvider(object: $0 as NSURL)] } ?? [] }
}

nonisolated struct FileActionsHandle: Equatable {
    let model: FileActionsModel?

    static func == (left: Self, right: Self) -> Bool { left.model === right.model }
}

struct FileActionsKey: PreferenceKey {
    nonisolated static var defaultValue: FileActionsHandle { FileActionsHandle(model: nil) }
    nonisolated static func reduce(value: inout FileActionsHandle, nextValue: () -> FileActionsHandle) {
        let next = nextValue()
        if next.model != nil { value = next }
    }
}
