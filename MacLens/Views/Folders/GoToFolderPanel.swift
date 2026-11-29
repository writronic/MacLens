import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum GoToFolderLayout {
    static let width: CGFloat = 460
    static let header: CGFloat = 36
    static let line: CGFloat = 1
    static let row: CGFloat = 28
    static let padding: CGFloat = 6
    static let maxRows = 4
    static let corner: CGFloat = 12
    static let fieldFont: CGFloat = 15
    static let fieldStart: CGFloat = 16
    static let fieldInset: CGFloat = 2
    static let fieldEnd: CGFloat = 54
    static let closeWidth: CGFloat = 48
    static let completionOverhang: CGFloat = 12
    static let typedWidth = width - (fieldStart - fieldInset) - fieldEnd - closeWidth - fieldInset * 2
    static let underTitleBar: CGFloat = 60

    static func height(rows: Int, missing: Bool) -> CGFloat {
        if missing { return header + line + row }
        guard rows > 0 else { return header }
        return header + line + padding + row * CGFloat(min(rows, maxRows)) + padding
    }

    static func frame(under window: NSRect, titleBar: CGFloat, height: CGFloat, scale: CGFloat, within visible: NSRect) -> NSRect {
        let aligned = { (value: CGFloat) in (value * scale).rounded() / scale }
        let reserved = max(height, Self.height(rows: maxRows, missing: false))
        let top = min(max(window.maxY - titleBar - underTitleBar, visible.minY + reserved), visible.maxY)
        let left = max(min(window.midX - width / 2, visible.maxX - width), visible.minX)
        return NSRect(x: aligned(left), y: aligned(top - height), width: width, height: height)
    }
}

extension NSPanel {
    func place(under window: NSWindow?) {
        guard let window else { return center() }
        let titleBar = window.frame.height - window.contentLayoutRect.height
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        setFrame(GoToFolderLayout.frame(under: window.frame, titleBar: titleBar, height: frame.height, scale: window.backingScaleFactor, within: visible), display: false)
    }
}

final class GoToFolderPanel: NSPanel {
    static let shared = GoToFolderPanel()

    let model = GoToFolderModel()
    private var fitting: AnyCancellable?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: GoToFolderLayout.width, height: GoToFolderLayout.header),
            styleMask: [.borderless, .closable], backing: .buffered, defer: false
        )
        tabbingMode = .disallowed
        title = String(localized: "Go to Folder", table: "Folders")
        isFloatingPanel = true
        hidesOnDeactivate = true
        isReleasedWhenClosed = false
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        isMovableByWindowBackground = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        let root = Root(frame: NSRect(origin: .zero, size: frame.size))
        let host = NSHostingView(rootView: GoToFolderContent(model: model))
        host.sizingOptions = []
        host.frame = root.bounds
        host.autoresizingMask = [.width, .height]
        root.addSubview(host)
        contentView = root
        model.closePanel = { [weak self] in self?.close() }
        fitting = model.$rows.combineLatest(model.$missing).sink { [weak self] rows, missing in
            self?.fit(GoToFolderLayout.height(rows: rows.count, missing: missing != nil))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override var canBecomeKey: Bool { true }

    override func performClose(_ sender: Any?) {
        model.close()
    }

    func show(for viewer: ViewerModel) {
        model.retarget(to: viewer)
        if !isVisible { place(under: NSApp.mainWindow ?? NSApp.keyWindow) }
        makeKeyAndOrderFront(nil)
        model.field?.selectText(nil)
    }

    private func fit(_ height: CGFloat) {
        guard frame.height != height else { return }
        setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: isVisible)
        invalidateShadow()
    }

    final class Root: NSVisualEffectView {
        private static let fieldKeys: Set<NSEvent.SpecialKey> = [
            .leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .pageUp, .pageDown, .delete, .deleteForward,
        ]

        var reselects = Action.goToFolder

        override init(frame: NSRect) {
            super.init(frame: frame)
            material = .menu
            blendingMode = .behindWindow
            state = .active
            let corner = GoToFolderLayout.corner
            let mask = NSImage(size: NSSize(width: corner * 2 + 1, height: corner * 2 + 1), flipped: false) { rect in
                NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner).fill()
                return true
            }
            mask.capInsets = NSEdgeInsets(top: corner, left: corner, bottom: corner, right: corner)
            mask.resizingMode = .stretch
            maskImage = mask
            autoresizingMask = [.width, .height]
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { return nil }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
                window?.performClose(nil)
                return true
            }
            guard event.type == .keyDown, let editor = window?.firstResponder as? NSText else {
                return super.performKeyEquivalent(with: event)
            }
            if let trigger = Trigger(event), trigger == StoredKeymap.shared.keymap.menuTrigger(reselects) {
                editor.selectAll(nil)
                return true
            }
            guard let key = event.specialKey, Self.fieldKeys.contains(key) else {
                return super.performKeyEquivalent(with: event)
            }
            editor.keyDown(with: event)
            return true
        }
    }
}

struct GoToFolderContent: View {
    @ObservedObject var model: GoToFolderModel

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                GoToFolderCompletion(typed: model.text, completion: model.completion)
                    .padding(.leading, GoToFolderLayout.fieldStart - GoToFolderLayout.fieldInset)
                    .padding(.trailing, GoToFolderLayout.closeWidth - GoToFolderLayout.completionOverhang)
                GoToFolderField(model: model)
                    .frame(maxWidth: .infinity)
                    .padding(.leading, GoToFolderLayout.fieldStart - GoToFolderLayout.fieldInset)
                    .padding(.trailing, GoToFolderLayout.closeWidth + GoToFolderLayout.fieldEnd)
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) { BoxClose { model.close() } }
            .frame(height: GoToFolderLayout.header)
            if let missing = model.missing {
                Divider()
                Text("MacLens can’t find “\(missing)”.", tableName: "Folders")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, GoToFolderLayout.fieldStart)
                    .frame(maxWidth: .infinity, minHeight: GoToFolderLayout.row, alignment: .leading)
            } else if !model.rows.isEmpty {
                Divider()
                rows
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(BoxOutline())
    }

    private var rows: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows.indices, id: \.self) { index in
                        GoToFolderRow(url: model.rows[index], selected: model.selected == index)
                            .onTapGesture(count: 2) { model.openRow(index) }
                            .simultaneousGesture(TapGesture().onEnded { model.select(index) })
                            .accessibilityAction { model.openRow(index) }
                            .id(index)
                    }
                }
                .padding(.vertical, GoToFolderLayout.padding)
            }
            .onChange(of: model.selected) { selected in
                if let selected { reader.scrollTo(selected) }
            }
        }
    }
}

struct BoxClose: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label { Text("Close", tableName: "Folders") } icon: { Image(systemName: "xmark.circle.fill") }
                .labelStyle(.iconOnly)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: GoToFolderLayout.closeWidth, height: GoToFolderLayout.header)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct BoxOutline: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: GoToFolderLayout.corner)
                .strokeBorder(scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

private struct GoToFolderRow: View {
    let url: URL
    let selected: Bool

    private var icon: NSImage {
        NSWorkspace.shared.icon(for: url.hasDirectoryPath ? .folder : UTType(filenameExtension: url.pathExtension) ?? .image)
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 16, height: 16)
            Text(verbatim: url.path)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
        }
        .padding(.horizontal, GoToFolderLayout.fieldStart - GoToFolderLayout.padding)
        .frame(maxWidth: .infinity, minHeight: GoToFolderLayout.row, maxHeight: GoToFolderLayout.row, alignment: .leading)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: GoToFolderLayout.padding).fill(Color(nsColor: .selectedContentBackgroundColor))
            }
        }
        .padding(.horizontal, GoToFolderLayout.padding)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: url.path))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
