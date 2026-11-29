import AppKit
import MacLensInterface
import SwiftUI
import UniformTypeIdentifiers

extension BatchModel.Panels {
    static func system(types: [UTType]) -> BatchModel.Panels {
        BatchModel.Panels(
            files: {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = types
                panel.allowsMultipleSelection = true
                panel.canChooseDirectories = false
                return panel.runModal() == .OK ? panel.urls : []
            },
            folders: {
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = true
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                return panel.runModal() == .OK ? panel.urls : []
            },
            output: {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = true
                return panel.runModal() == .OK ? panel.url : nil
            },
            alert: { folder, error in
                let alert = NSAlert()
                alert.messageText = String(localized: "MacLens can’t open the folder “\(folder.lastPathComponent)”.")
                alert.informativeText = error.reason(folder: true)
                alert.runModal()
            },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
        )
    }
}

final class BatchWindow: NSWindowController {
    static let frameName = "batch"

    let model: BatchModel

    init(model: BatchModel) {
        self.model = model
        super.init(window: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(prefill picture: URL? = nil) {
        if window == nil { build() }
        showWindow(nil)
        if let picture { Task { await model.prefill(from: picture) } }
    }

    private func build() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: BatchView.width, height: BatchView.emptyHeight),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.identifier = NSUserInterfaceItemIdentifier(Self.frameName)
        window.title = String(localized: "Batch Resize", table: "Batch")
        let host = NSHostingController(rootView: BatchView(model: model) { [weak window] in window?.performClose(nil) })
        host.sizingOptions = [.preferredContentSize]
        window.contentViewController = host
        if !window.setFrameUsingName(Self.frameName) { window.center() }
        window.setFrameAutosaveName(Self.frameName)
        self.window = window
    }
}
