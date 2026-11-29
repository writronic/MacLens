import AppKit
import SwiftUI

struct AdjustSizeView: View {
    private enum Field {
        case width, height
    }

    @State var model: AdjustSizeModel
    let done: (AdjustSizeModel?) -> Void
    @FocusState private var focus: Field?

    var body: some View {
        VStack(alignment: .trailing, spacing: 20) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("Width:", tableName: "Edit").gridColumnAlignment(.trailing)
                    field(text: Binding(get: { model.widthText }, set: { model.type(width: $0) }), label: Text("Width:", tableName: "Edit"))
                        .focused($focus, equals: .width)
                    Picker("", selection: Binding(get: { model.unit }, set: { model.switchUnit(to: $0) })) {
                        Text("pixels", tableName: "Edit").tag(AdjustSizeModel.Unit.pixels)
                        Text("percent", tableName: "Edit").tag(AdjustSizeModel.Unit.percent)
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
                GridRow {
                    Text("Height:", tableName: "Edit")
                    field(text: Binding(get: { model.heightText }, set: { model.type(height: $0) }), label: Text("Height:", tableName: "Edit"))
                        .focused($focus, equals: .height)
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Toggle(isOn: Binding(get: { model.proportional }, set: { model.scale(proportionally: $0) })) {
                        Text("Scale proportionally", tableName: "Edit")
                    }
                    .toggleStyle(.checkbox)
                    .gridCellColumns(2)
                    .padding(.top, 8)
                }
                GridRow {
                    Text("Resulting Size:", tableName: "Edit")
                    Text(model.resultingSize).gridCellColumns(2)
                }
            }
            HStack(spacing: 8) {
                Button { done(nil) } label: { Text("Cancel", tableName: "Edit") }
                    .keyboardShortcut(.cancelAction)
                Button { done(model) } label: { Text("OK", tableName: "Edit") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canApply)
            }
        }
        .padding(20)
        .fixedSize()
        .onAppear { focus = .width }
    }

    private func field(text: Binding<String>, label: Text) -> some View {
        TextField(text: text) { label }
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .frame(width: 80)
    }
}

@MainActor
final class AdjustSizeSession {
    private var finish: ((AdjustSizeModel?) -> Void)?
    private var sheet: NSWindow?
    private weak var parent: NSWindow?

    static func present(_ model: AdjustSizeModel, on window: NSWindow?) async -> AdjustSizeModel? {
        guard let window else { return nil }
        return await AdjustSizeSession().run(model, on: window)
    }

    private func run(_ model: AdjustSizeModel, on parent: NSWindow) async -> AdjustSizeModel? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let host = NSHostingController(rootView: AdjustSizeView(model: model) { [weak self] in self?.close($0) })
                let sheet = NSWindow(contentViewController: host)
                sheet.tabbingMode = .disallowed
                sheet.styleMask = [.titled]
                sheet.setContentSize(host.sizeThatFits(in: .zero))
                self.sheet = sheet
                self.parent = parent
                finish = { continuation.resume(returning: $0) }
                parent.beginSheet(sheet)
            }
        } onCancel: {
            Task { @MainActor in self.close(nil) }
        }
    }

    private func close(_ result: AdjustSizeModel?) {
        guard let finish else { return }
        self.finish = nil
        if let sheet { parent?.endSheet(sheet) }
        finish(result)
    }
}

struct AdjustSizeItem: View {
    let edit: EditModel?
    private let enabled: Bool

    init(edit: EditModel?, viewer: ViewerModel?) {
        self.edit = edit
        enabled = viewer != nil && edit?.canStartAdjustSize == true
    }

    var body: some View {
        Button { edit?.adjustSize() } label: { Text("Adjust Size…", tableName: "Edit") }
            .disabled(!enabled)
    }
}
