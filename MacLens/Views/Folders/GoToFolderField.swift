import AppKit
import SwiftUI

struct GoToFolderField: NSViewRepresentable {
    let model: GoToFolderModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSTextField {
        let field = PathField()
        let prompt = String(localized: "Enter a Path", table: "Folders")
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: GoToFolderLayout.fieldFont)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        model.field = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        guard field.stringValue != model.text else { return }
        field.stringValue = model.text
        field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
    }

    final class PathField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            (currentEditor() as? NSTextView)?.insertionPointColor = .controlAccentColor
            return accepted
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: GoToFolderModel

        init(model: GoToFolderModel) { self.model = model }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { model.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                model.submit()
            case #selector(NSResponder.cancelOperation(_:)):
                model.escape()
            case #selector(NSResponder.moveUp(_:)):
                model.moveSelection(by: -1)
            case #selector(NSResponder.moveDown(_:)):
                model.moveSelection(by: 1)
            case #selector(NSResponder.insertTab(_:)):
                return model.complete()
            default:
                return false
            }
            return true
        }
    }
}

struct GoToFolderCompletion: NSViewRepresentable {
    let typed: String
    let completion: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.setAccessibilityElement(false)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let font = NSFont.systemFont(ofSize: GoToFolderLayout.fieldFont)
        let shown = NSMutableAttributedString(string: typed, attributes: [.font: font, .foregroundColor: NSColor.clear])
        guard !completion.isEmpty, shown.size().width <= GoToFolderLayout.typedWidth else {
            field.attributedStringValue = NSAttributedString()
            return
        }
        shown.append(NSAttributedString(string: completion, attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor]))
        field.attributedStringValue = shown
    }
}
