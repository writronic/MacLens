import AppKit
import Foundation
import MacLensInterface
import SwiftUI

struct InspectorWindow: ViewModifier {
    let context: ViewerContext
    @Environment(\.metadataEditor) private var editor
    @State private var holder = Holder()
    @State private var actions: FileActionsModel?

    private final class Holder {
        weak var window: NSWindow?
    }

    func body(content: Content) -> some View {
        content
            .background(WindowAccess { window in
                holder.window = window
                context.delegate.windows.nextTurn {
                    if holder.window === window, window.isMainWindow { follow() }
                }
            })
            .onPreferenceChange(FileActionsKey.self) { handle in
                actions = handle.model
                if InspectorPanel.shared.model.followed === context.model { InspectorPanel.shared.model.actions = handle.model }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { note in
                if (note.object as? NSWindow) === holder.window { follow() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                if (note.object as? NSWindow) === holder.window { InspectorPanel.shared.model.unfollow(context.model) }
            }
            .onAppear { [chain = context.chain, model = context.model, editor, holder] in
                chain.join(.inspector) { action, repeated, _ in
                    guard let stars = InspectorAction(rawValue: action.rawValue)?.stars else { return nil }
                    guard model.current != nil else { return false }
                    if !repeated {
                        InspectorPanel.shared.model.use(editor)
                        InspectorPanel.shared.rate(stars, in: model, window: holder.window)
                    }
                    return true
                }
            }
    }

    private func follow() {
        InspectorPanel.shared.follow(context.model, editor: editor)
        InspectorPanel.shared.model.followedWindow = holder.window
        InspectorPanel.shared.model.actions = actions
        context.delegate.inspector = InspectorPanel.shared.model
    }
}

extension InspectorPanel {
    func rate(_ stars: Int, in viewer: ViewerModel?, window: NSWindow?) {
        guard let viewer, let url = viewer.current else { return }
        let origin = WriteOrigin(viewer: viewer, window: window, undo: window?.undoManager)
        model.rate(stars, of: url, from: origin) { [weak viewer, panel] in
            if !panel.isVisible { viewer?.messages.show(InspectorAction.title(stars: stars), for: .seconds(1)) }
        }
    }
}
