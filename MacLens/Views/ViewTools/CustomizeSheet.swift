import AppKit
import Combine
import Foundation
import SwiftUI

final class BarCustomizer: ObservableObject {
    @Published var shows = false
    @Published var lift: BarLift?
    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    func open() {
        defaults.set(true, forKey: ViewToolsOptions.showsToolbar.key)
        defaults.set(false, forKey: ViewToolsOptions.interfaceHidden.key)
        shows = true
    }

    func close() { shows = false }
}

struct CustomizeSheet: View {
    enum Move: CaseIterable {
        case toToolbar, toStatusBar, left, right, remove

        var title: String {
            switch self {
            case .toToolbar: BarMenus.title(.across, from: .bottom)
            case .toStatusBar: BarMenus.title(.across, from: .top)
            case .left: BarMenus.title(.left, from: .top)
            case .right: BarMenus.title(.right, from: .top)
            case .remove: BarMenus.title(.remove, from: .top)
            }
        }
    }

    static let traySize: CGFloat = 84
    static let rowSize: CGFloat = 64

    static func moved(_ layout: BarLayout, _ move: Move, _ tool: BarTool, inTray: Bool, at slot: BarSlot? = nil) -> BarLayout? {
        switch move {
        case .toToolbar, .toStatusBar:
            let bar: BarSlot.Bar = move == .toToolbar ? .top : .bottom
            guard let slot = slot ?? layout.slot(of: tool) else {
                var placed = layout
                placed[bar].append(tool)
                return placed
            }
            return slot.bar == bar ? nil : layout.applying(.across, at: slot)
        case .left, .right, .remove:
            guard !inTray else { return nil }
            return BarMenus.moved(layout, move == .left ? .left : move == .right ? .right : .remove, tool, at: slot)
        }
    }

    static func run(_ move: Move, on tool: BarTool, inTray: Bool, at slot: BarSlot? = nil, in defaults: UserDefaults) {
        guard let layout = moved(ViewToolsOptions.barLayout.read(defaults), move, tool, inTray: inTray, at: slot) else { return }
        defaults.set(layout.rawValue, forKey: ViewToolsOptions.barLayout.key)
    }

    static func menu(_ tool: BarTool, inTray: Bool, at slot: BarSlot? = nil, in defaults: UserDefaults) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.allowsContextMenuPlugIns = false
        let layout = ViewToolsOptions.barLayout.read(defaults)
        for move in Move.allCases {
            let item = GalleryMenuAction.item(move.title) { run(move, on: tool, inTray: inTray, at: slot, in: defaults) }
            item.isEnabled = moved(layout, move, tool, inTray: inTray, at: slot) != nil
            menu.addItem(item)
        }
        return menu
    }

    static func useDefaultSet(in defaults: UserDefaults) {
        defaults.set(BarLayout.standard.rawValue, forKey: ViewToolsOptions.barLayout.key)
    }

    static func facts(_ facts: StatusFacts) -> String {
        (facts.rows().first ?? []).compactMap { fact in
            if case .text(let text) = fact { return text }
            return nil
        }
        .joined(separator: " | ")
    }

    static func name(_ tool: BarTool) -> Text {
        switch tool {
        case .previousNext: Text("Prev/Next", tableName: "ViewTools")
        case .space: Text("Space", tableName: "ViewTools")
        case .flexibleSpace: Text("Flexible Space", tableName: "ViewTools")
        default: ToolView.title(tool.items[0])
        }
    }

    let defaults: UserDefaults
    let title: String
    let facts: String
    let done: () -> Void
    @AppStorage private var layout: BarLayout
    @AppStorage private var show: ToolbarShow
    @State private var frames: [BarDragRow.Place: [Int: CGRect]] = [:]
    @State private var hover: BarSlot?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    init(defaults: UserDefaults, title: String, facts: String, done: @escaping () -> Void) {
        self.defaults = defaults
        self.title = title
        self.facts = facts
        self.done = done
        _layout = AppStorage(wrappedValue: ViewToolsOptions.barLayout.fallback, ViewToolsOptions.barLayout.key, store: defaults)
        _show = AppStorage(wrappedValue: ViewToolsOptions.toolbarShow.fallback, ViewToolsOptions.toolbarShow.key, store: defaults)
    }
}

extension CustomizeSheet {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Drag your favorite items into the toolbar…", tableName: "ViewTools")
            drags(.tray) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.traySize), spacing: 8, alignment: .top), count: 8), alignment: .leading, spacing: 10) {
                    ForEach(Array(BarLayout.tray.enumerated()), id: \.element) { index, tool in
                        tile(tool, inTray: true).background(Self.frame(index, in: .tray))
                    }
                }
            }
            heading(Text("Toolbar", tableName: "ViewTools"))
            drags(.bar(.top)) { row(.top) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text("Toolbar", tableName: "ViewTools"))
            heading(Text("Status Bar", tableName: "ViewTools"))
            drags(.bar(.bottom)) { row(.bottom) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text("Status Bar", tableName: "ViewTools"))
            HStack {
                Text("… or drag the default set into the toolbar.", tableName: "ViewTools")
                Spacer()
                Button { Self.useDefaultSet(in: defaults) } label: { Text("Use Default Set", tableName: "ViewTools") }
            }
            .padding(.top, 6)
            drags(.defaultSet) { defaultSet }
            HStack {
                Picker(selection: $show) {
                    ForEach(ToolbarShow.allCases, id: \.self) { Text(verbatim: BarMenus.title($0)).tag($0) }
                } label: {
                    Text("Show:", tableName: "ViewTools")
                }
                .pickerStyle(.menu)
                .fixedSize()
                Spacer()
                Button(action: done) { Text("Done", tableName: "ViewTools") }
            }
            .padding(.top, 4)
        }
        .font(.system(size: 13))
        .padding(20.5)
        .frame(width: 800)
        .background(EscapeKey(action: done))
    }

    private func heading(_ text: Text) -> some View {
        text.font(.system(size: 13, weight: .semibold)).padding(.top, 4)
    }

    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}

extension CustomizeSheet {
    private func drags(_ place: BarDragRow.Place, @ViewBuilder _ content: () -> some View) -> some View {
        let lit = hover.map { place == .bar($0.bar) } ?? false
        return box { content() }
            .coordinateSpace(name: place)
            .onPreferenceChange(BarDragRow.Frames.self) { frames[place] = $0 }
            .overlay {
                if lit {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .controlAccentColor), lineWidth: 1.5)
                }
            }
            .overlay {
                BarDragRow(
                    place: place, defaults: defaults, frames: frames[place] ?? [:], mirrored: place == .bar(.top) && direction == .rightToLeft,
                    image: { picture($0) }
                ) { gap in
                    guard case .bar(let bar) = place else { return }
                    hover = gap.map { BarSlot(bar: bar, index: $0) }
                }
                .accessibilityHidden(true)
            }
    }

    private static func frame(_ index: Int, in place: BarDragRow.Place) -> some View {
        GeometryReader { Color.clear.preference(key: BarDragRow.Frames.self, value: [index: $0.frame(in: CoordinateSpace.named(place))]) }
    }

    private var insertion: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(Color(nsColor: .controlAccentColor))
            .frame(width: 2, height: 44)
            .padding(.leading, 1)
            .frame(width: Self.rowSize, alignment: .leading)
            .accessibilityHidden(true)
    }

    private func picture(_ source: BarDrag.Source) -> NSImage? {
        let renderer = ImageRenderer(content: dragFace(source).environment(\.colorScheme, colorScheme))
        renderer.scale = displayScale
        return renderer.nsImage
    }

    @ViewBuilder private func dragFace(_ source: BarDrag.Source) -> some View {
        switch source {
        case .tray(let tool):
            face(tool, width: Self.traySize)
        case .placed(let slot):
            if layout[slot.bar].indices.contains(slot.index) { face(layout[slot.bar][slot.index], width: Self.rowSize) }
        case .defaultSet:
            defaultSet.padding(10)
        }
    }
}

extension CustomizeSheet {
    private func row(_ bar: BarSlot.Bar) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 2) {
                if bar == .top {
                    fixed(Text("Show Sidebar", tableName: "ViewTools")) { face(symbols: ["sidebar.left"], caption: Text("Show Sidebar", tableName: "ViewTools"), width: Self.rowSize) }
                    fixed(Text("Title", tableName: "ViewTools")) { field(title, width: 140) }
                } else {
                    fixed(Text("General Info", tableName: "ViewTools")) { field(facts, width: 190) }
                }
                HStack(alignment: .top, spacing: 2) {
                    ForEach(Array(layout.entries(bar).enumerated()), id: \.element.id) { index, entry in
                        if hover == BarSlot(bar: bar, index: index) { insertion }
                        tile(entry.tool, inTray: false, at: BarSlot(bar: bar, index: index)).background(Self.frame(index, in: .bar(bar)))
                    }
                    if hover == BarSlot(bar: bar, index: layout[bar].count) { insertion }
                }
                .environment(\.layoutDirection, bar == .bottom ? .leftToRight : direction)
                if bar == .top {
                    fixed(Text("Search", tableName: "ViewTools")) { face(symbols: ["magnifyingglass"], caption: Text("Search", tableName: "ViewTools"), width: Self.rowSize) }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var direction: LayoutDirection { NSApp.userInterfaceLayoutDirection == .rightToLeft ? .rightToLeft : .leftToRight }

    private func fixed(_ name: Text, @ViewBuilder _ content: () -> some View) -> some View {
        content()
            .opacity(0.4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
    }

    private func field(_ text: String, width: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 8)
            .frame(width: width, height: 26)
            .background(Color(nsColor: Availability.quaternaryFill), in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 4)
    }

    private func tile(_ tool: BarTool, inTray: Bool, at slot: BarSlot? = nil) -> some View {
        let items = ForEach(Move.allCases, id: \.self) { move in
            Button(move.title) { Self.run(move, on: tool, inTray: inTray, at: slot, in: defaults) }
                .disabled(Self.moved(layout, move, tool, inTray: inTray, at: slot) == nil)
        }
        return Menu { items } label: { face(tool, width: inTray ? Self.traySize : Self.rowSize) }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .contextMenu { items }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Self.name(tool))
            .accessibilityAction(named: Text(verbatim: Move.toToolbar.title)) { Self.run(.toToolbar, on: tool, inTray: inTray, at: slot, in: defaults) }
            .accessibilityAction(named: Text(verbatim: Move.toStatusBar.title)) { Self.run(.toStatusBar, on: tool, inTray: inTray, at: slot, in: defaults) }
            .accessibilityAction(named: Text(verbatim: Move.left.title)) { Self.run(.left, on: tool, inTray: inTray, at: slot, in: defaults) }
            .accessibilityAction(named: Text(verbatim: Move.right.title)) { Self.run(.right, on: tool, inTray: inTray, at: slot, in: defaults) }
            .accessibilityAction(named: Text(verbatim: Move.remove.title)) { Self.run(.remove, on: tool, inTray: inTray, at: slot, in: defaults) }
    }

    private func face(_ tool: BarTool, width: CGFloat) -> some View {
        let menu: Set<BarTool> = [.tools, .navigation, .quickSettings]
        return face(
            symbols: tool.items.map(ToolView.symbol) + (menu.contains(tool) ? ["chevron.down"] : []),
            caption: Self.name(tool), width: width, spacer: tool.isSpace ? tool : nil
        )
    }

    private func face(symbols: [String], caption: Text, width: CGFloat, spacer: BarTool? = nil) -> some View {
        VStack(spacing: 4) {
            if let spacer {
                Capsule()
                    .strokeBorder(Color(nsColor: .tertiaryLabelColor), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .overlay {
                        if spacer == .flexibleSpace {
                            Self.flexibleArrow
                                .stroke(Color(nsColor: .secondaryLabelColor), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                                .frame(width: 16, height: 16)
                        }
                    }
                    .frame(width: 40, height: 26)
            } else {
                HStack(spacing: 4) {
                    ForEach(symbols.indices, id: \.self) { index in
                        if index > 0, symbols.count == 2, symbols[1] == "chevron.right" {
                            Rectangle().fill(Color(nsColor: .tertiaryLabelColor)).frame(width: 1, height: 12)
                        }
                        Image(systemName: symbols[index]).font(.system(size: symbols[index] == "chevron.down" ? 8 : 13, weight: symbols[index] == "chevron.down" ? .semibold : .regular))
                    }
                }
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(width: symbols.first == "chevron.left" ? 52 : 40, height: 26)
                .background { Availability.statusButtonFace(active: false, lit: false) }
            }
            caption
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: .labelColor))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: width, alignment: .top)
        .contentShape(Rectangle())
    }

    private static let flexibleArrow = Path { path in
        path.move(to: CGPoint(x: 8.0 / 3, y: 8))
        path.addLine(to: CGPoint(x: 40.0 / 3, y: 8))
        path.move(to: CGPoint(x: 5, y: 31.0 / 3))
        path.addLine(to: CGPoint(x: 8.0 / 3, y: 8))
        path.addLine(to: CGPoint(x: 5, y: 17.0 / 3))
        path.move(to: CGPoint(x: 11, y: 31.0 / 3))
        path.addLine(to: CGPoint(x: 40.0 / 3, y: 8))
        path.addLine(to: CGPoint(x: 11, y: 17.0 / 3))
    }

    private var defaultSet: some View {
        HStack(alignment: .top, spacing: 12) {
            part(Text("Toolbar", tableName: "ViewTools"), BarLayout.standard.top)
            Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1, height: 60)
            part(Text("Status Bar", tableName: "ViewTools"), BarLayout.standard.bottom)
                .environment(\.layoutDirection, .leftToRight)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("default set of toolbar items", tableName: "ViewTools"))
    }

    private func part(_ label: Text, _ tools: [BarTool]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            label.font(.system(size: 10)).foregroundStyle(Color(nsColor: .secondaryLabelColor))
            HStack(alignment: .top, spacing: 2) {
                ForEach(tools, id: \.self) { face($0, width: Self.rowSize) }
            }
        }
    }
}

struct EscapeKey: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) { view.action = action }

    final class KeyView: NSView {
        var action: () -> Void = {}
        var buttons: () -> Int = { NSEvent.pressedMouseButtons }
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.closes(on: event) else { return event }
                self.action()
                return nil
            }
        }

        func closes(on event: NSEvent) -> Bool {
            let owners = [window, window?.sheetParent].compactMap { $0 }
            return owners.contains { $0 === event.window } && event.keyCode == 53 && buttons() & 1 == 0
                && event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        }
    }
}
