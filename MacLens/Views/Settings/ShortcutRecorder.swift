import AppKit
import Foundation

final class ShortcutRecorder {
    private let center: NotificationCenter
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    init(center: NotificationCenter = .default) {
        self.center = center
    }

    var isListening: Bool { monitor != nil }

    func start(in window: NSWindow?, handle: @escaping @MainActor (NSEvent) -> NSEvent?, lost: @escaping @MainActor () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseDown, .scrollWheel]) { handle($0) }
        let names: [(Notification.Name, AnyObject?)] = [
            (NSWindow.didResignKeyNotification, window),
            (NSApplication.didResignActiveNotification, nil),
        ]
        observers = names.map { name, object in
            center.addObserver(forName: name, object: object, queue: nil) { _ in
                MainActor.assumeIsolated { lost() }
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for observer in observers { center.removeObserver(observer) }
        observers = []
    }
}
