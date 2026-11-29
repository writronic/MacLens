import AppKit
import Combine
import Foundation

@MainActor
enum ArchivePasswordAlert {
    static func make(name: String, retry: Bool) -> (alert: NSAlert, field: NSSecureTextField) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Enter the password for “\(name)”.", table: "Archives")
        alert.informativeText = retry ? String(localized: "The password is incorrect. Try again.", table: "Archives") : ""
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel", table: "Archives"))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        field.placeholderString = String(localized: "Password", table: "Archives")
        alert.buttons[1].keyEquivalent = "\u{1b}"
        alert.accessoryView = field
        alert.layout()
        alert.window.initialFirstResponder = field
        return (alert, field)
    }
}

@MainActor
final class ArchivePasswordAsker: ObservableObject {
    typealias Present = @MainActor (NSAlert, NSWindow, @escaping @MainActor (NSApplication.ModalResponse) -> Void) -> @MainActor () -> Void

    weak var window: NSWindow?
    var present: Present = { alert, window, done in
        alert.beginSheetModal(for: window, completionHandler: done)
        return { [weak window] in window?.endSheet(alert.window) }
    }
    private var generation = 0
    private var active: Int?
    private var dismiss: (@MainActor () -> Void)?
    private var closing: AnyCancellable?

    func ask(_ name: String, retry: Bool) async -> String? {
        guard let window, !Task.isCancelled else { return nil }
        generation += 1
        let mine = generation
        let (alert, field) = ArchivePasswordAlert.make(name: name, retry: retry)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                active = mine
                closing = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window).sink { [weak self] _ in
                    self?.end(mine)
                }
                dismiss = present(alert, window) { [weak self] response in
                    if self?.active == mine {
                        self?.active = nil
                        self?.dismiss = nil
                        self?.closing = nil
                    }
                    continuation.resume(returning: response == .alertFirstButtonReturn ? field.stringValue : nil)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.end(mine) }
        }
    }

    private func end(_ mine: Int) {
        guard active == mine else { return }
        dismiss?()
    }
}
