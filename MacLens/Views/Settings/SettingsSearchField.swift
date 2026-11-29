import AppKit
import SwiftUI

struct SettingsSearchField: NSViewRepresentable {
    @ObservedObject var model: SettingsSearchModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        let label = String(localized: "Search", table: "Settings")
        field.placeholderString = label
        field.setAccessibilityLabel(label)
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed)
        model.field = field
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.model = model
        model.field = field
        if field.stringValue != model.query { field.stringValue = model.query }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var model: SettingsSearchModel

        init(model: SettingsSearchModel) { self.model = model }

        @objc func changed(_ sender: NSSearchField) { model.query = sender.stringValue }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { model.query = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)): model.moveDown()
            case #selector(NSResponder.moveUp(_:)): model.moveUp()
            case #selector(NSResponder.insertNewline(_:)): model.openSelection()
            case #selector(NSResponder.cancelOperation(_:)):
                if model.escape() == .close { control.window?.performClose(nil) }
            default: return false
            }
            return true
        }
    }
}
