import AppKit
import Combine
import SwiftUI

final class WelcomeWindow: NSWindowController, NSWindowDelegate, ObservableObject {
    typealias Confirm = (NSWindow, @escaping (Bool) -> Void) -> Void

    static let identifier = NSUserInterfaceItemIdentifier("welcome")

    @Published var page = WelcomePage.welcome
    @Published private(set) var hasFullDiskAccess = false

    let bundle: Bundle
    let engine: VideoEngineRowModel
    let open: (URL) -> Void
    let reopen: @MainActor () throws -> Void
    let confirmRemove: (NSAlert) -> Bool
    var probe: @MainActor () async -> Bool
    var finished: () -> Void = {}
    private let confirm: Confirm?
    private var defaults: UserDefaults?
    private(set) var checking: Task<Void, Never>?

    init(
        engine: VideoEngineRowModel,
        bundle: Bundle = .main,
        open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        probe: @escaping @MainActor () async -> Bool = { await FullDiskAccess.granted() },
        confirm: Confirm? = nil,
        reopen: @escaping @MainActor () throws -> Void = { try Relaunch.relaunch() },
        confirmRemove: @escaping (NSAlert) -> Bool = { $0.runModal() == .alertFirstButtonReturn }
    ) {
        self.engine = engine
        self.bundle = bundle
        self.open = open
        self.probe = probe
        self.confirm = confirm
        self.reopen = reopen
        self.confirmRemove = confirmRemove
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: WelcomeLayout.contentSize), styleMask: WelcomeLayout.styleMask, backing: .buffered, defer: false)
        window.title = "MacLens"
        window.identifier = Self.identifier
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        super.init(window: window)
        window.delegate = self
        let host = NSHostingController(rootView: WelcomeRoot(controller: self))
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(WelcomeLayout.contentSize)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show() {
        window?.center()
        showWindow(nil)
        refreshAccess()
    }

    func present(_ defaults: UserDefaults) {
        self.defaults = defaults
        page = WelcomePage(rawValue: WelcomeOptions.page.read(defaults)) ?? .welcome
        show()
        if window?.isVisible == true {
            defaults.set(true, forKey: WelcomeOptions.shown.key)
            remember()
        } else {
            finished()
        }
    }

    func refreshAccess() {
        checking?.cancel()
        let probe = probe
        checking = Task { [self] in
            let granted = await probe()
            if !Task.isCancelled { hasFullDiskAccess = granted }
        }
    }

    func grant() {
        open(FullDiskAccess.settings)
    }

    func turn(to target: WelcomePage?) {
        guard !isRepeatClick, let target else { return }
        page = target
        remember()
    }

    func pressMain() {
        guard !isRepeatClick else { return }
        if let next = page.next {
            page = next
            remember()
        } else {
            finish()
        }
    }

    func finish() {
        done()
        window?.close()
    }

    func closeAsked() {
        guard let window, windowShouldClose(window) else { return }
        window.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard page.warnsOnClose else {
            done()
            return true
        }
        guard sender.attachedSheet == nil else { return false }
        ask(sender) { [self] closes in
            if closes { finish() }
        }
        return false
    }

    private func remember() {
        guard window?.isVisible == true else { return }
        defaults?.set(page.rawValue, forKey: WelcomeOptions.page.key)
    }

    private func done() {
        defaults?.removeObject(forKey: WelcomeOptions.page.key)
        finished()
    }

    private var isRepeatClick: Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp else { return false }
        return event.clickCount > 1
    }

    private func ask(_ window: NSWindow, answer: @escaping (Bool) -> Void) {
        if let confirm {
            confirm(window, answer)
            return
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Are you sure you want to close this window?", table: "Welcome", bundle: bundle)
        alert.informativeText = String(localized: "This window opens again only after Reset Settings.", table: "Welcome", bundle: bundle)
        alert.addButton(withTitle: String(localized: "Close", table: "Welcome", bundle: bundle))
        alert.addButton(withTitle: String(localized: "Cancel", table: "Welcome", bundle: bundle)).keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { answer($0 == .alertFirstButtonReturn) }
    }
}

private struct WelcomeRoot: View {
    @ObservedObject var controller: WelcomeWindow

    var body: some View {
        WelcomeContent(
            page: controller.page, bundle: controller.bundle, hasFullDiskAccess: controller.hasFullDiskAccess,
            turn: controller.turn, pressMain: controller.pressMain, grant: controller.grant, open: controller.open,
            engine: controller.engine, reopen: controller.reopen, confirmRemove: controller.confirmRemove
        )
            .overlay {
                Button { controller.closeAsked() } label: { Text(verbatim: "") }
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if controller.window?.isVisible == true { controller.refreshAccess() }
            }
            .onChange(of: controller.page) { page in
                NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
                    .announcement: page.title(bundle: controller.bundle), .priority: NSAccessibilityPriorityLevel.high.rawValue,
                ])
            }
    }
}
