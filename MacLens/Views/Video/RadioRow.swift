import AppKit
import SwiftUI

struct RadioRow: NSViewRepresentable {
    let title: String
    let isOn: Bool
    let isEnabled: Bool
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(radioButtonWithTitle: title, target: context.coordinator, action: #selector(Coordinator.clicked))
        button.setAccessibilityRole(.radioButton)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.title = title
        button.state = isOn ? .on : .off
        button.isEnabled = isEnabled
    }

    final class Coordinator: NSObject {
        var action: () -> Void = {}

        @objc func clicked() { action() }
    }
}
