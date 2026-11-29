import AppKit
import MacLensInterface
import SwiftUI

struct EditWindow: ViewModifier {
    let context: ViewerContext
    @Environment(\.pictureEditor) private var editor

    func body(content: Content) -> some View {
        content.modifier(Slot(context: context, edit: EditModel(viewer: context.model, editor: editor)))
    }

    private struct Slot: ViewModifier {
        let context: ViewerContext
        @StateObject private var edit: EditModel
        @Environment(\.contactSheetShows) private var contactSheetShows
        @Environment(\.metadataEditor) private var metadataEditor
        @Environment(\.viewerGallery) private var gallery
        @State private var actions: FileActionsModel?

        init(context: ViewerContext, edit: @autoclosure @escaping () -> EditModel) {
            self.context = context
            _edit = StateObject(wrappedValue: edit())
        }

        func body(content: Content) -> some View {
            content
                .background(WindowAccess { window in
                    edit.attach(window)
                    edit.closeGate.holds = context.delegate.windows.holdsClose
                    context.delegate.windows.nextTurn {
                        if window.isMainWindow { becameMain() }
                    }
                })
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { note in
                    if (note.object as? NSWindow) === edit.window { becameMain() }
                }
                .focusedSceneObject(edit)
                .environmentObject(edit)
                .onPreferenceChange(FileActionsKey.self) { [edit] in
                    actions = $0.model
                    $0.model?.fillConvert(from: edit, copying: metadataEditor)
                }
                .onChange(of: contactSheetShows) { [edit] in edit.contactSheetShows = $0 }
                .onReceive(context.slideshow.$isRunning) { [edit] in edit.slideshowRuns = $0 }
                .onAppear { [context, edit] in
                    edit.join()
                    edit.cropScroller = { [zoom = context.zoom] in zoom.scroller }
                    edit.contactSheetShows = contactSheetShows
                    context.chain.join(.edit) { action, repeated, _ in edit.perform(action, repeated: repeated) }
                    context.chain.joinEscape(.edit) { edit.closeCrop() }
                    context.delegate.edits.add(edit)
                    context.delegate.editor = edit.editor
                }
        }

        private func becameMain() {
            InspectorPanel.shared.model.edit = edit
            AdjustColorWindow.shared.retarget(AdjustColorFocus(edit: edit, zoom: context.zoom, actions: actions, gallery: gallery, find: nil))
        }
    }
}

final class EditCloseGate: NSObject, NSWindowDelegate {
    nonisolated(unsafe) weak var original: (any NSWindowDelegate)?
    private weak var edit: EditModel?
    var holds: (@MainActor (NSWindow) -> Bool)?

    init(edit: EditModel) {
        self.edit = edit
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if edit?.asksAtClose == true, holds?(sender) == true { return false }
        if edit?.asksToLeave({ [weak sender] in sender?.performClose(nil) }, closing: true) == true { return false }
        return original?.windowShouldClose?(sender) ?? true
    }

    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposed: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        let options = original?.window?(window, willUseFullScreenPresentationOptions: proposed) ?? proposed
        return options.isSuperset(of: [.fullScreen, .autoHideMenuBar]) ? options.union(.autoHideToolbar) : options
    }

    func windowWillClose(_ notification: Notification) {
        edit?.windowClosed = true
        original?.windowWillClose?(notification)
    }
}
