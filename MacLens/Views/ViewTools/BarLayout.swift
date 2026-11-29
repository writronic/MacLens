import Foundation

nonisolated enum BarTool: String, CaseIterable, Sendable {
    case open, zoomOut, zoomIn, actualSize, zoomToFit, previousNext, rotateLeft, rotateRight, flipHorizontal, tools, navigation, quickSettings, share, space, flexibleSpace

    var isSpace: Bool { self == .space || self == .flexibleSpace }

    var items: [ViewerToolbar.Item] {
        switch self {
        case .open: [.open]
        case .zoomOut: [.zoomOut]
        case .zoomIn: [.zoomIn]
        case .actualSize: [.actualSize]
        case .zoomToFit: [.zoomToFit]
        case .previousNext: [.previous, .next]
        case .rotateLeft: [.rotateLeft]
        case .rotateRight: [.rotateRight]
        case .flipHorizontal: [.flipHorizontal]
        case .tools: [.tools]
        case .navigation: [.navigation]
        case .quickSettings: [.quickSettings]
        case .share: [.share]
        case .space, .flexibleSpace: []
        }
    }

    init?(item: ViewerToolbar.Item) {
        guard let tool = Self.allCases.first(where: { $0.items.contains(item) }) else { return nil }
        self = tool
    }
}

nonisolated enum ToolbarShow: String, CaseIterable, Sendable {
    case iconAndText, iconOnly, textOnly
}

nonisolated struct BarEntry: Identifiable, Equatable, Sendable {
    let id: String
    let tool: BarTool
}

nonisolated enum ToolbarEntry: Identifiable, Equatable, Sendable {
    case item(ViewerToolbar.Item)
    case space(String)
    case flexibleSpace(String)

    var id: String {
        switch self {
        case .item(let item): item.rawValue
        case .space(let id), .flexibleSpace(let id): id
        }
    }
}

nonisolated struct BarSlot: Equatable, Sendable {
    nonisolated enum Bar: Sendable {
        case top, bottom

        var other: Bar { self == .top ? .bottom : .top }
    }

    var bar: Bar
    var index: Int
}

nonisolated enum BarMove: CaseIterable, Sendable {
    case across, left, right, remove
}

nonisolated struct BarLayout: RawRepresentable, Equatable, Sendable {
    static let standard = BarLayout(
        top: [.rotateLeft, .rotateRight, .flipHorizontal, .tools, .navigation, .quickSettings, .share],
        bottom: [.previousNext, .zoomOut, .zoomIn]
    )

    static let tray = BarTool.allCases

    var top: [BarTool]
    var bottom: [BarTool]

    init(top: [BarTool], bottom: [BarTool]) {
        self.top = top
        self.bottom = bottom
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        var seen: Set<BarTool> = []
        func tools(_ part: Substring) -> [BarTool] {
            part.split(separator: ",").compactMap { BarTool(rawValue: String($0)) }.filter { $0.isSpace || seen.insert($0).inserted }
        }
        top = tools(parts[0])
        bottom = tools(parts[1])
    }

    var rawValue: String {
        [top, bottom].map { $0.map(\.rawValue).joined(separator: ",") }.joined(separator: "|")
    }

    subscript(bar: BarSlot.Bar) -> [BarTool] {
        get { bar == .top ? top : bottom }
        set {
            if bar == .top { top = newValue } else { bottom = newValue }
        }
    }

    func moving(from source: BarSlot, to target: BarSlot) -> BarLayout {
        guard self[source.bar].indices.contains(source.index) else { return self }
        var layout = self
        let tool = layout[source.bar].remove(at: source.index)
        layout[target.bar].insert(tool, at: min(max(target.index, 0), layout[target.bar].count))
        return layout
    }

    func movingLeft(_ slot: BarSlot) -> BarLayout {
        moving(from: slot, to: BarSlot(bar: slot.bar, index: slot.index - 1))
    }

    func movingRight(_ slot: BarSlot) -> BarLayout {
        moving(from: slot, to: BarSlot(bar: slot.bar, index: slot.index + 1))
    }

    func removing(_ slot: BarSlot) -> BarLayout {
        guard self[slot.bar].indices.contains(slot.index) else { return self }
        var layout = self
        layout[slot.bar].remove(at: slot.index)
        return layout
    }

    func entries(_ bar: BarSlot.Bar) -> [BarEntry] {
        var counts: [BarTool: Int] = [:]
        return self[bar].map { tool in
            guard tool.isSpace else { return BarEntry(id: tool.rawValue, tool: tool) }
            counts[tool, default: 0] += 1
            return BarEntry(id: "\(tool.rawValue).\(counts[tool] ?? 0)", tool: tool)
        }
    }

    var toolbarEntries: [ToolbarEntry] {
        entries(.top).flatMap { entry -> [ToolbarEntry] in
            switch entry.tool {
            case .space: [.space(entry.id)]
            case .flexibleSpace: [.flexibleSpace(entry.id)]
            default: entry.tool.items.map(ToolbarEntry.item)
            }
        }
    }

    func slot(of tool: BarTool) -> BarSlot? {
        guard !tool.isSpace else { return nil }
        if let index = top.firstIndex(of: tool) { return BarSlot(bar: .top, index: index) }
        return bottom.firstIndex(of: tool).map { BarSlot(bar: .bottom, index: $0) }
    }

    func applying(_ move: BarMove, at slot: BarSlot, mirrored: Bool = false) -> BarLayout? {
        guard self[slot.bar].indices.contains(slot.index) else { return nil }
        switch move {
        case .across:
            return moving(from: slot, to: BarSlot(bar: slot.bar.other, index: self[slot.bar.other].count))
        case .left, .right:
            let target = slot.index + ((move == .left) != mirrored ? -1 : 1)
            guard self[slot.bar].indices.contains(target) else { return nil }
            return moving(from: slot, to: BarSlot(bar: slot.bar, index: target))
        case .remove:
            return removing(slot)
        }
    }

    func stepsShown(toolbarShows: Bool, statusBarOn: Bool) -> Bool {
        (toolbarShows && top.contains(.previousNext)) || (statusBarOn && bottom.contains(.previousNext))
    }
}
