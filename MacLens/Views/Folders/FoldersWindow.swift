import SwiftUI

nonisolated enum ViewerFindKey: EnvironmentKey {
    static var defaultValue: FindModel? { nil }
}

extension EnvironmentValues {
    var viewerFind: FindModel? {
        get { self[ViewerFindKey.self] }
        set { self[ViewerFindKey.self] = newValue }
    }
}

struct FoldersWindow: ViewModifier {
    let context: ViewerContext

    func body(content: Content) -> some View {
        content.modifier(Slot(context: context, find: FindModel(viewer: context.model)))
    }

    static func perform(_ action: Action, repeated: Bool, find: FindModel) -> Bool? {
        switch action {
        case .randomItem:
            guard find.viewer.canRandomItem else { return false }
            if !repeated { find.viewer.randomItem() }
        case .goToItem:
            guard find.viewer.canGoToItem else { return false }
            if !repeated { find.viewer.goToItem() }
        default:
            return find.perform(action, repeated: repeated)
        }
        return true
    }

    private struct Slot: ViewModifier {
        let context: ViewerContext
        @StateObject private var find: FindModel

        init(context: ViewerContext, find: @autoclosure @escaping () -> FindModel) {
            self.context = context
            _find = StateObject(wrappedValue: find())
        }

        func body(content: Content) -> some View {
            content
                .background(FindField(find: find))
                .searchable(text: $find.text, placement: .toolbar, prompt: Text("Search", tableName: "Folders"))
                .searchSuggestions {
                    ForEach(find.rows) { row in
                        VStack(alignment: .leading) {
                            Text(row.name)
                            if !row.folder.isEmpty { Text(verbatim: row.folder).foregroundStyle(.secondary) }
                        }
                        .searchCompletion(row.path)
                    }
                }
                .onSubmit(of: .search) { [find] in find.submit() }
                .focusedSceneObject(find)
                .environment(\.viewerFind, find)
                .background(WindowAccess { [find] in find.window = $0 })
                .onAppear { [context, find] in
                    context.chain.join(.folders) { action, repeated, _ in FoldersWindow.perform(action, repeated: repeated, find: find) }
                }
        }
    }
}
