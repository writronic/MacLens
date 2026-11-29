import AppKit
import Foundation
import MacLensInterface
import SwiftUI

nonisolated enum TagList {
    enum Addition: Equatable {
        case add([String])
        case nothing
        case invalid
    }

    static func adding(_ text: String, to names: [String]) -> Addition {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .nothing }
        if name.contains(where: \.isNewline) { return .invalid }
        if names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { return .nothing }
        return .add(names + [name])
    }

    static func removing(_ name: String, from names: [String]) -> [String]? {
        guard let index = names.firstIndex(of: name) else { return nil }
        var rest = names
        rest.remove(at: index)
        return rest
    }

    static func dot(_ color: Int, in colors: [NSColor]) -> NSColor? {
        color > 0 && colors.indices.contains(color) ? colors[color] : nil
    }
}

nonisolated enum TagFlow {
    static func rows(widths: [CGFloat], in width: CGFloat, spacing: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (index, item) in widths.enumerated() {
            if index > start, used + spacing + item > width {
                rows.append(start..<index)
                start = index
                used = item
            } else {
                used = index == start ? item : used + spacing + item
            }
        }
        if start < widths.count { rows.append(start..<widths.count) }
        return rows
    }
}

struct TagFlowLayout: Layout {
    var spacing: CGFloat = 4
    var stretchesLast = true
    var trailing = false

    private func arranged(_ subviews: Subviews, in width: CGFloat) -> (rows: [Range<Int>], sizes: [CGSize]) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return (TagFlow.rows(widths: sizes.map(\.width), in: width, spacing: spacing), sizes)
    }

    private func height(_ sizes: ArraySlice<CGSize>) -> CGFloat { sizes.map(\.height).max() ?? 0 }

    private func rowWidth(_ row: Range<Int>, _ sizes: [CGSize]) -> CGFloat {
        row.map { sizes[$0].width }.reduce(0, +) + spacing * CGFloat(row.count - 1)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (rows, sizes) = arranged(subviews, in: proposal.width ?? .infinity)
        let heights = rows.map { height(sizes[$0]) }
        let widest = rows.map { rowWidth($0, sizes) }.max() ?? 0
        return CGSize(
            width: proposal.width ?? widest,
            height: heights.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (rows, sizes) = arranged(subviews, in: bounds.width)
        var y = bounds.minY
        for row in rows {
            let rowHeight = height(sizes[row])
            var x = trailing ? bounds.maxX - min(rowWidth(row, sizes), bounds.width) : bounds.minX
            for index in row {
                var width = min(sizes[index].width, bounds.width)
                if stretchesLast, index == subviews.count - 1 { width = max(width, bounds.maxX - x) }
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (rowHeight - sizes[index].height) / 2), anchor: .topLeading,
                    proposal: ProposedViewSize(width: width, height: sizes[index].height))
                x += width + spacing
            }
            y += rowHeight + spacing
        }
    }
}

struct TagToken: View {
    let tag: FinderTag
    let dot: NSColor?
    let remove: () -> Void
    let copy: () -> Void
    let copyAll: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if let dot { Circle().fill(Color(nsColor: dot)).frame(width: 8, height: 8) }
            Text(tag.name).font(.system(size: 11)).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 12, height: 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Remove “\(tag.name)”", table: "Inspector"))
        }
        .padding(.horizontal, 6)
        .frame(height: 16)
        .background(Capsule().fill(Color(nsColor: .quaternaryLabelColor)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tag.name)
        .contextMenu {
            Button(action: copy) { Text("Copy", tableName: "Inspector") }
            Button(action: copyAll) { Text("Copy All", tableName: "Inspector") }
        }
    }
}

struct TagAddField: View {
    let send: (String) -> Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let label = String(localized: "Add Tag", table: "Inspector")
        TextField(label, text: $text, prompt: Text(label))
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .frame(minWidth: 60)
            .focused($focused)
            .onSubmit(commit)
            .onExitCommand { text = "" }
            .onChange(of: focused) { if !$0 { commit() } }
            .onDisappear(perform: commit)
            .accessibilityLabel(label)
    }

    private func commit() {
        guard !text.isEmpty, send(text) else { return }
        text = ""
    }
}

struct TagsSection: View {
    @ObservedObject var model: InspectorModel

    static func row(_ names: [String]) -> InspectorRow {
        InspectorRow(label: "Tags", value: names.joined(separator: ", "))
    }

    var body: some View {
        if case .facts(let url, let info) = model.content {
            let names = info.tags.map(\.name)
            let colors = NSWorkspace.shared.fileLabelColors
            VStack(alignment: .leading, spacing: 6) {
                Text("Tags", tableName: "Inspector").font(.headline)
                TagFlowLayout {
                    ForEach(Array(info.tags.enumerated()), id: \.offset) { _, tag in
                        TagToken(
                            tag: tag, dot: TagList.dot(tag.color, in: colors),
                            remove: { model.removeTag(tag.name, shown: info.tags, from: url) },
                            copy: { model.copy(Self.row(names)) },
                            copyAll: { model.copyAll() })
                    }
                    TagAddField { model.addTag($0, shown: info.tags, to: url) }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: .separatorColor)))
                .disabled(!model.canWrite([]))
            }
            .id(url)
        }
    }
}
