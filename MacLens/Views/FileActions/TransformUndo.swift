import Foundation

@MainActor
final class TransformUndo {
    var undoManager: @MainActor () -> UndoManager? = { nil }

    nonisolated init() {}

    func register(back old: Orientation, named name: String, on viewer: ViewerModel) {
        undoManager()?.registerStep(self, title: name) { [self, weak viewer] in
            guard let viewer else { return }
            register(back: viewer.orientation, named: name, on: viewer)
            viewer.restore(old)
        }
    }

    func drop() { undoManager()?.removeAllActions(withTarget: self) }
}
