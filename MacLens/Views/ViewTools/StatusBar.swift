import AppKit
import Combine
import SwiftUI

struct StatusBar: View {
    nonisolated struct Spots: PreferenceKey, Equatable, Sendable {
        static let defaultValue = Spots()

        static func reduce(value: inout Spots, nextValue: () -> Spots) {
            let next = nextValue()
            value.bar = next.bar ?? value.bar
            value.tools.merge(next.tools) { $1 }
        }

        var bar: CGRect?
        var tools: [Int: CGRect] = [:]
    }

    static let button: CGFloat = 28
    static let half: CGFloat = 34
    static let menu: CGFloat = 42
    static let gap: CGFloat = 14
    static let space: CGFloat = 16

    let facts: StatusFacts
    let tools: [BarTool]
    let show: ToolbarShow
    let inputs: ViewerToolbar.Inputs
    let model: ViewerModel
    let zoom: ZoomModel
    let slideshow: SlideshowModel
    let toolItems: ToolsItems
    let navigation: NavigationItems
    var clock: VideoBarModel?
    var lift: BarLift?

    var body: some View {
        let rows = current.rows()
        let covered = inputs.sheet
        let shapes = rows.indices.map { (row: $0, centred: true, kept: tools.count) }
            + (0...tools.count).reversed().map { (row: rows.count - 1, centred: false, kept: $0) }
        VStack(spacing: 0) {
            Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
            ViewThatFits(in: .horizontal) {
                ForEach(shapes.indices, id: \.self) { index in
                    row(rows[shapes[index].row], centred: shapes[index].centred, kept: shapes[index].kept)
                }
            }
            .padding(.horizontal, Availability.statusBarSide)
            .frame(maxHeight: .infinity)
        }
        .frame(height: StatusFacts.height)
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(Self.spot { Spots(bar: $0) })
        .clipped()
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Status Bar", tableName: "ViewTools"))
        .accessibilityIdentifier("status-bar")
        .transformPreference(Spots.self) { if covered { $0 = Spots() } }
    }

    private var current: StatusFacts { StatusFacts.shown(facts, timed: clock != nil) }

    private func row(_ shown: [StatusFacts.Fact], centred: Bool, kept: Int) -> some View {
        HStack(spacing: Self.gap) {
            factsView(shown).frame(maxWidth: .infinity, alignment: .leading)
            group(Array(tools.prefix(kept)))
            if centred {
                factsView(shown).hidden().accessibilityHidden(true).frame(maxWidth: .infinity)
            } else {
                Color.clear.frame(minWidth: 0, maxWidth: .infinity, maxHeight: 0).accessibilityHidden(true)
            }
            if tools.dropFirst(kept).contains(where: { !$0.isSpace }) { more(Array(tools.dropFirst(kept))) }
        }
        .background(Self.spot { _ in Spots() })
    }

    private static func spot(_ spots: @escaping (CGRect) -> Spots) -> some View {
        GeometryReader { Color.clear.preference(key: Spots.self, value: spots($0.frame(in: CoordinateSpace.named(BarMenus.space)))) }
    }

    private func factsView(_ shown: [StatusFacts.Fact]) -> some View {
        Availability.statusFactsBox(
            HStack(spacing: 10) {
                ForEach(shown.indices, id: \.self) { index in
                    if index > 0 { Rectangle().fill(Color(nsColor: .tertiaryLabelColor)).frame(width: 1, height: 12).accessibilityHidden(true) }
                    switch shown[index] {
                    case .text(let text): Text(verbatim: text)
                    case .zoom: ZoomFact(zoom: zoom, facts: current)
                    case .time: if let clock { TimeFact(clock: clock) }
                    }
                }
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .lineLimit(1)
        )
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func group(_ shown: [BarTool]) -> some View {
        let cells = Self.cells(shown.count, lift: lift)
        let drawn: [BarTool?] = cells.map { $0.map { shown[$0] } ?? lift?.tool }
        return HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.element) { position, cell in
                Group {
                    if let cell {
                        tool(shown[cell]).background(Self.spot { Spots(tools: [cell: $0]) })
                    } else if let lift {
                        landing(lift.tool)
                    }
                }
                .padding(.leading, position == 0 ? 0 : Self.lead(drawn[position - 1], drawn[position]))
            }
        }
        .fixedSize(horizontal: !shown.contains(.flexibleSpace), vertical: true)
        .environment(\.layoutDirection, .leftToRight)
    }

    static func cells(_ count: Int, lift: BarLift?) -> [Int?] {
        var cells: [Int?] = (0..<count).filter { lift?.from != BarSlot(bar: .bottom, index: $0) }
        if let gap = lift?.gap, gap.bar == .bottom {
            cells.insert(nil, at: cells.firstIndex { ($0 ?? 0) >= gap.index } ?? cells.count)
        }
        return cells
    }

    @ViewBuilder private func landing(_ lifted: BarTool) -> some View {
        if lifted.isSpace {
            Color.clear.frame(width: Self.space, height: Self.button).accessibilityHidden(true)
        } else {
            tool(lifted).hidden().accessibilityHidden(true)
        }
    }

    private static func lead(_ before: BarTool?, _ tool: BarTool?) -> CGFloat {
        guard before?.isSpace != true, tool?.isSpace != true else { return 0 }
        return before == .previousNext || tool == .previousNext ? 8 : 6
    }

    @ViewBuilder private func tool(_ tool: BarTool) -> some View {
        if tool == .space {
            Color.clear.frame(width: Self.space, height: Self.button).contentShape(Rectangle())
        } else if tool == .flexibleSpace {
            Spacer(minLength: 0).frame(height: Self.button).contentShape(Rectangle())
        } else if tool == .previousNext {
            Availability.statusCapsule(
                HStack(spacing: 0) {
                    view(.previous)
                    Rectangle().fill(Color(nsColor: .tertiaryLabelColor)).frame(width: 1, height: 14).accessibilityHidden(true)
                    view(.next)
                }
                .frame(height: Self.button)
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Prev/Next", tableName: "ViewTools"))
        } else {
            ForEach(tool.items, id: \.self) { view($0) }
        }
    }

    private func view(_ item: ViewerToolbar.Item, place: ToolView.Place = .statusBar, show: ToolbarShow? = nil) -> ToolView {
        ToolView(item: item, show: show ?? self.show, inputs: inputs, model: model, zoom: zoom, slideshow: slideshow, tools: toolItems, navigation: navigation, place: place)
    }

    private func more(_ rest: [BarTool]) -> some View {
        Menu {
            ForEach(rest.flatMap(\.items), id: \.self) { view($0, place: .toolbar, show: .iconOnly) }
        } label: {
            Image(systemName: "chevron.right.2").font(.system(size: 14))
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .modifier(StatusLook(width: Self.button, padded: false))
        .accessibilityLabel(Text("more toolbar items", tableName: "ViewTools"))
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct ZoomFact: View {
    let zoom: ZoomModel
    let facts: StatusFacts
    @State private var state = ZoomState()

    var body: some View {
        Text(verbatim: facts.percent(state).map { ZoomPercent.text($0) } ?? "")
            .onReceive(zoom.$state.removeDuplicates()) { state = $0 }
    }
}

private struct TimeFact: View {
    let clock: VideoBarModel
    @State private var text = ""

    var body: some View {
        Text(verbatim: text)
            .onReceive(clock.times) { text = $0 }
    }
}
