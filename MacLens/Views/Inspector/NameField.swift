import AppKit
import SwiftUI

private final class NameTextField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { currentEditor()?.selectedRange = RenameName.baseRange(of: stringValue) }
        return became
    }
}

struct NameField: NSViewRepresentable {
    @ObservedObject var model: InspectorModel
    let label: String

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NameTextField(string: model.shownName)
        field.delegate = context.coordinator
        field.controlSize = .small
        field.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        field.bezelStyle = .roundedBezel
        field.cell?.lineBreakMode = .byTruncatingMiddle
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.model = model
        field.setAccessibilityLabel(label)
        guard !coordinator.dirty else { return }
        coordinator.show(in: field)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 160, height: nsView.intrinsicContentSize.height)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var model: InspectorModel
        var file: URL?
        var dirty = false
        private(set) var committing: Task<Void, Never>?

        init(_ model: InspectorModel) {
            self.model = model
        }

        func show(in field: NSControl) {
            dirty = false
            file = model.content.url
            field.isEnabled = model.canRenameOrMove
            field.stringValue = model.shownName
        }

        func controlTextDidChange(_ notification: Notification) { dirty = true }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard dirty, committing == nil, let field = notification.object as? NSTextField, let file else { return }
            let text = field.stringValue
            let model = model
            committing = Task { [weak self] in
                await model.rename(to: text, of: file)
                self?.committing = nil
                self?.show(in: field)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            show(in: control)
            return true
        }
    }
}
