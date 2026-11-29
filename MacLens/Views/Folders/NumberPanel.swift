import AppKit
import SwiftUI

class NumberPanel: NSPanel, NSTextFieldDelegate {
    static let shared = NumberPanel()

    let field = GoToFolderField.PathField()
    private var submit: @MainActor (String) -> Bool = { _ in false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: GoToFolderLayout.width, height: GoToFolderLayout.header),
            styleMask: [.borderless, .closable], backing: .buffered, defer: false
        )
        tabbingMode = .disallowed
        isFloatingPanel = true
        hidesOnDeactivate = true
        isReleasedWhenClosed = false
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: GoToFolderLayout.fieldFont)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.delegate = self
        let root = GoToFolderPanel.Root(frame: NSRect(origin: .zero, size: frame.size))
        root.reselects = .goToItem
        let host = NSHostingView(rootView: NumberBox { [weak self] in self?.close() })
        host.sizingOptions = []
        host.frame = root.bounds
        host.autoresizingMask = [.width, .height]
        root.addSubview(host)
        let height = field.intrinsicContentSize.height
        field.frame = NSRect(
            x: GoToFolderLayout.fieldStart - GoToFolderLayout.fieldInset, y: (GoToFolderLayout.header - height) / 2,
            width: GoToFolderLayout.width - GoToFolderLayout.fieldStart + GoToFolderLayout.fieldInset - GoToFolderLayout.closeWidth, height: height
        )
        field.autoresizingMask = [.width]
        root.addSubview(field)
        contentView = root
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    static func numbers(in locale: Locale) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        formatter.allowsFloats = false
        formatter.isLenient = false
        return formatter
    }

    override var canBecomeKey: Bool { true }

    override func performClose(_ sender: Any?) {
        close()
    }

    func show(title: String, text: String, submit: @escaping @MainActor (String) -> Bool) {
        self.title = title
        self.submit = submit
        field.setAccessibilityLabel(title)
        field.stringValue = text
        if !isVisible { place(under: NSApp.mainWindow ?? NSApp.keyWindow) }
        makeKeyAndOrderFront(nil)
        selectNumber()
    }

    private func selectNumber() {
        field.selectText(nil)
        (field.currentEditor() as? NSTextView)?.selectedTextAttributes = [.backgroundColor: NumberBoxLook.selection]
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if submit(textView.string) { close() } else { selectNumber() }
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        default:
            return false
        }
        return true
    }
}

enum NumberBoxLook {
    static let darkFill = Color(white: 40.0 / 255).opacity(0.86)

    static let selection = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.systemBlue.withAlphaComponent(0.45) : .selectedTextBackgroundColor
    }
}

struct NumberBox: View {
    @Environment(\.colorScheme) private var scheme
    let close: () -> Void

    var body: some View {
        BoxClose(action: close)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .background(scheme == .dark ? NumberBoxLook.darkFill : .clear, in: RoundedRectangle(cornerRadius: GoToFolderLayout.corner))
            .modifier(BoxOutline())
    }
}
