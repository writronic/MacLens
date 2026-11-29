import AppKit
import MacLensInterface
import SwiftUI
import UniformTypeIdentifiers

extension BatchChoices.Mode {
    var title: String {
        switch self {
        case .original: String(localized: "Original Size", table: "Batch")
        case .percentage: String(localized: "Percentage", table: "Batch")
        case .width: String(localized: "Width", table: "Batch")
        case .height: String(localized: "Height", table: "Batch")
        case .widthAndHeight: String(localized: "Width and Height", table: "Batch")
        }
    }
}

extension BatchCompression {
    var title: String {
        switch self {
        case .none: String(localized: "None", table: "Batch")
        case .lossless: String(localized: "Lossless", table: "Batch")
        case .lossy: String(localized: "Lossy", table: "Batch")
        }
    }
}

struct BatchView: View {
    static let width: CGFloat = 920
    static let emptyHeight: CGFloat = 485

    @ObservedObject var model: BatchModel
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                BatchFiles(model: model)
                    .frame(width: 400)
                    .frame(maxHeight: .infinity)
                Divider()
                BatchOptionsColumn(model: model)
                    .frame(width: 519)
                    .frame(maxHeight: .infinity)
            }
            .frame(minHeight: 400)
            if model.showsLog {
                Divider()
                BatchLog(lines: model.log)
            }
            Divider()
            BatchBar(model: model, close: close)
        }
        .frame(width: Self.width)
    }
}

private struct BatchBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.1)))
    }
}

private struct BatchFiles: View {
    @ObservedObject var model: BatchModel

    var body: some View {
        let shown = model.visibleFiles
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { model.addFiles() } label: { Text("Add Files…", tableName: "Batch") }
                Button { Task { await model.addFolders() } } label: { Text("Add Folder…", tableName: "Batch") }
                Spacer(minLength: 0)
                TextField(text: $model.filter, prompt: Text("Filter", tableName: "Batch")) { Text("Filter", tableName: "Batch") }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 124)
            }
            .disabled(model.isRunning)
            BatchFileList(model: model, urls: shown, running: model.isRunning)
                .equatable()
                .overlay {
                    if shown.isEmpty { Text("No Images", tableName: "Batch").allowsHitTesting(false) }
                }
            HStack {
                Text("\(shown.count) images", tableName: "Batch").font(.system(size: 11))
                Spacer(minLength: 0)
                Button { model.removeAll() } label: { Text("Remove All", tableName: "Batch") }
                    .disabled(model.files.isEmpty)
            }
            .disabled(model.isRunning)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 20)
    }
}

private struct BatchFileList: View, Equatable {
    let model: BatchModel
    let urls: [URL]
    let running: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.urls == rhs.urls && lhs.running == rhs.running
    }

    var body: some View {
        List {
            ForEach(Array(urls.enumerated()), id: \.element) { index, url in
                BatchRow(model: model, url: url, running: running)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.04))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .modifier(BatchBox())
    }
}

private struct BatchRow: View {
    @ObservedObject var model: BatchModel
    let url: URL
    let running: Bool
    @State private var facts: BatchModel.Facts?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "photo").frame(width: 16).accessibilityHidden(true)
            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(verbatim: pixels).font(.system(size: 11).monospacedDigit()).frame(width: 80, alignment: .trailing)
            Group {
                if let bytes = facts?.bytes { Text(bytes, format: .byteCount(style: .file)) } else { Text(verbatim: "") }
            }
            .font(.system(size: 11))
            .frame(width: 52, alignment: .trailing)
            Button { model.remove(url) } label: {
                Label { Text("Remove “\(url.lastPathComponent)”", tableName: "Batch") } icon: { Image(systemName: "xmark.circle.fill") }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .frame(width: 14)
            .opacity(hovering && !running ? 1 : 0)
            .disabled(running)
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .task(id: model.revision) {
            let fresh = await model.facts(for: url)
            if !Task.isCancelled { facts = fresh }
        }
    }

    private var pixels: String {
        facts?.pixels.map { "\(Int($0.width)) × \(Int($0.height))" } ?? ""
    }
}

private struct BatchOptionsColumn: View {
    @ObservedObject var model: BatchModel

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
            row(Text("Output Folder:", tableName: "Batch")) {
                HStack(spacing: 8) {
                    Text(verbatim: outputPath)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .padding(.horizontal, 6)
                        .frame(width: 260, height: 24, alignment: .leading)
                        .modifier(BatchBox())
                    Button { model.chooseOutput() } label: { Text("Choose…", tableName: "Batch") }
                }
            }
            row(Text("Resize:", tableName: "Batch")) {
                Picker(selection: $model.choices.mode) {
                    ForEach(BatchChoices.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: { Text("Resize:", tableName: "Batch") }
                .labelsHidden()
                .frame(width: 180)
            }
            if model.choices.mode == .percentage {
                GridRow {
                    Color.clear.frame(width: 0, height: 0)
                    HStack(spacing: 6) {
                        TextField("", value: $model.choices.percent, format: .number).frame(width: 80)
                        Text("%", tableName: "Batch")
                    }
                }
            }
            if model.choices.mode == .width || model.choices.mode == .widthAndHeight {
                row(Text("Width:", tableName: "Batch")) { pixelField($model.choices.width, Text("Width:", tableName: "Batch")) }
            }
            if model.choices.mode == .height || model.choices.mode == .widthAndHeight {
                row(Text("Height:", tableName: "Batch")) { pixelField($model.choices.height, Text("Height:", tableName: "Batch")) }
            }
            if model.choices.mode == .widthAndHeight {
                GridRow {
                    Color.clear.frame(width: 0, height: 0)
                    Toggle(isOn: $model.choices.keepsAspect) { Text("Scale proportionally", tableName: "Batch") }
                }
            }
            row(Text("Format:", tableName: "Batch")) {
                Picker(selection: formatBinding) {
                    Text("Same as Original", tableName: "Batch").tag(String?.none)
                    ForEach(model.formats, id: \.rawValue) { format in
                        Text(UTType(format.rawValue)?.localizedDescription ?? format.rawValue).tag(Optional(format.rawValue))
                    }
                } label: { Text("Format:", tableName: "Batch") }
                .labelsHidden()
                .frame(width: 180)
            }
            row(Text("Quality:", tableName: "Batch")) {
                HStack(spacing: 8) {
                    Toggle(isOn: $model.choices.usesQuality) { Text("Quality", tableName: "Batch") }.labelsHidden()
                    Slider(value: qualityBinding, in: 1...100, step: 1) { Text("Quality", tableName: "Batch") }
                        .labelsHidden()
                        .frame(width: 200)
                        .disabled(!model.choices.usesQuality)
                    Text(verbatim: "\(model.choices.quality)").frame(width: 24, alignment: .trailing)
                }
            }
            row(Text("Compression:", tableName: "Batch")) {
                Picker(selection: $model.choices.compression) {
                    ForEach(BatchCompression.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: { Text("Compression:", tableName: "Batch") }
                .labelsHidden()
                .frame(width: 180)
            }
            row(Text("Thumbnail Sets:", tableName: "Batch")) {
                HStack(spacing: 8) {
                    Text(verbatim: "\(model.thumbnailCount)").frame(width: 40, height: 24).modifier(BatchBox())
                    Stepper(value: $model.thumbnailCount, in: 0...BatchChoices.thumbnailLimit) { Text("Thumbnail Sets:", tableName: "Batch") }
                        .labelsHidden()
                }
            }
            if model.thumbnailCount > 0 {
                GridRow {
                    Color.clear.frame(width: 0, height: 0)
                    Text("Folder", tableName: "Batch").font(.system(size: 11))
                }
                ForEach(0..<model.thumbnailCount, id: \.self) { index in
                    GridRow {
                        Color.clear.frame(width: 0, height: 0)
                        BatchThumbnailRow(model: model, index: index)
                    }
                }
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .disabled(model.isRunning)
    }

    private var outputPath: String {
        model.outputFolder.map { NSString(string: $0.path(percentEncoded: false)).abbreviatingWithTildeInPath } ?? ""
    }

    private var formatBinding: Binding<String?> {
        Binding(
            get: { model.choices.format.flatMap { chosen in model.formats.contains { $0.rawValue == chosen } ? chosen : nil } },
            set: { model.choices.format = $0 }
        )
    }

    private var qualityBinding: Binding<Double> {
        Binding(get: { Double(model.choices.quality) }, set: { model.choices.quality = Int($0) })
    }

    private func row<Content: View>(_ title: Text, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            title
                .frame(width: 112, alignment: .trailing)
                .gridColumnAlignment(.trailing)
            content()
        }
    }

    private func pixelField(_ value: Binding<Int>, _ label: Text) -> some View {
        HStack(spacing: 6) {
            TextField("", value: value, format: .number)
                .frame(width: 80)
                .accessibilityLabel(label)
            Text("pixels", tableName: "Batch")
        }
    }
}

private struct BatchThumbnailRow: View {
    @ObservedObject var model: BatchModel
    let index: Int

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: folder).frame(width: 150)
            Picker(selection: kind) {
                ForEach([BatchChoices.Mode.percentage, .width, .height], id: \.self) { Text($0.title).tag($0) }
            } label: { Text("Resize:", tableName: "Batch") }
            .labelsHidden()
            .frame(width: 120)
            .id(model.thumbnailRefresh)
            TextField("", value: value, format: .number).frame(width: 44).id(model.thumbnailRefresh)
            if kind.wrappedValue == .percentage { Text("%", tableName: "Batch") } else { Text("pixels", tableName: "Batch") }
        }
    }

    private var set: BatchThumbnailSet? {
        model.choices.thumbnails.indices.contains(index) ? model.choices.thumbnails[index] : nil
    }

    private func update(_ change: (BatchThumbnailSet) -> BatchThumbnailSet) {
        guard let set else { return }
        model.choices.thumbnails[index] = change(set)
    }

    private var folder: Binding<String> {
        Binding(get: { set?.folder ?? "" }, set: { name in update { var copy = $0; copy.folder = name; return copy } })
    }

    private var kind: Binding<BatchChoices.Mode> {
        Binding(get: { set?.mode ?? .percentage }, set: { mode in model.setThumbnail(index, mode: mode) })
    }

    private var value: Binding<Double> {
        Binding(get: { set?.value ?? 0 }, set: { number in model.setThumbnail(index, value: number) })
    }
}

private struct BatchLog: View {
    let lines: [BatchModel.LogLine]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(lines) { BatchLogRow(line: $0).id($0.id) }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: lines.count) { _ in
                if let last = lines.last { proxy.scrollTo(last.id) }
            }
        }
        .frame(height: 120)
        .modifier(BatchBox())
        .padding(.vertical, 12)
        .padding(.horizontal, 20)
    }
}

struct BatchLogRow: View {
    let line: BatchModel.LogLine

    var body: some View {
        HStack(spacing: 6) {
            symbol.font(.system(size: 11)).frame(width: 14, height: 14)
            switch line.kind {
            case .wrote:
                Text(line.name)
                if let old = line.oldSize, let new = line.newSize {
                    Text(verbatim: old)
                    Image(systemName: "arrow.right").font(.system(size: 11))
                    Text(verbatim: new)
                }
            case .failed(let cannotSave):
                Text(line.name).fontWeight(.semibold)
                if cannotSave {
                    Text("Can’t write this file.", tableName: "Batch")
                } else {
                    Text("Can’t open this image.", tableName: "Batch")
                }
            case .diskFull:
                Text(line.name).fontWeight(.semibold)
                Text("The disk is full.", tableName: "Inspector")
            case .backup:
                Text(line.name)
            case .done:
                Text("Done", tableName: "Batch")
            case .canceled:
                Text("Canceled", tableName: "Batch")
            }
        }
        .font(.system(size: 12))
        .frame(height: 18)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var symbol: some View {
        switch line.kind {
        case .wrote: Image(systemName: "checkmark")
        case .failed, .diskFull: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .backup: Image(systemName: "folder")
        case .done, .canceled: Color.clear
        }
    }
}

private struct BatchBar: View {
    @ObservedObject var model: BatchModel
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if model.showsLog {
                ProgressView(value: Double(model.completed), total: Double(max(model.total, 1)))
                    .frame(width: 240)
                Text(String(format: String(localized: "%1$lld of %2$lld", table: "Batch"), model.completed, model.total))
                    .font(.system(size: 11))
            }
            Spacer(minLength: 0)
            switch model.state {
            case .idle:
                start
            case .running:
                Button { model.cancel() } label: { Text("Cancel", tableName: "Batch") }
                start
            case .canceling:
                Text("Stopping…", tableName: "Batch")
                start
            case .finished(let cancelled):
                if cancelled {
                    Button(action: close) { Text("Close", tableName: "Batch") }
                    start
                } else {
                    Button { model.showInFinder() } label: { Text("Show in Finder", tableName: "Batch") }
                    Button(action: close) { Text("Close", tableName: "Batch") }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 20)
        .frame(height: 56)
    }

    private var start: some View {
        Button { model.start() } label: { Text("Start", tableName: "Batch") }
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canStart)
    }
}
