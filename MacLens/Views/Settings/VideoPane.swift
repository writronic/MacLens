import AppKit
import Foundation
import SwiftUI

struct VideoPane: View {
    @ObservedObject var model: VideoEngineRowModel
    let reopen: @MainActor () throws -> Void

    var body: some View {
        Form {
            if model.isKnown {
                VideoPaneSections(model: model, reopen: reopen)
            }
        }
        .formStyle(.grouped)
        .task { await model.follow() }
    }
}

struct VideoPaneSections: View {
    @ObservedObject var model: VideoEngineRowModel
    let reopen: @MainActor () throws -> Void
    var confirm: (NSAlert) -> Bool = { $0.runModal() == .alertFirstButtonReturn }

    var body: some View {
        Section {
            VideoEngineChoices(model: model, reopen: reopen, confirm: confirm)
        } header: {
            Text("Video Engine", tableName: "VideoEngine")
        }
        if model.isInstalled {
            Section {
                Toggle(isOn: $model.updatesAutomatically) {
                    Text("Automatically update MacLens’s engine", tableName: "VideoEngine")
                }
                .toggleStyle(.switch)
                HStack(spacing: 10) {
                    Button { Task { await model.check() } } label: { Text("Check for Updates", tableName: "VideoEngine") }
                        .accessibilityLabel(Text("Check for engine updates", tableName: "VideoEngine"))
                        .disabled(model.isChecking)
                    if model.isChecking {
                        ProgressView().controlSize(.small)
                    } else if let line = model.checkLine {
                        VideoEngineChoices.lineView(line)
                    }
                }
            } header: {
                Text("MacLens’s Engine", tableName: "VideoEngine")
            }
        }
    }

    static func removeAlert(freeing bytes: Int64) -> NSAlert {
        let size = bytes.formatted(.byteCount(style: .file))
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove MacLens’s engine?", table: "VideoEngine")
        alert.informativeText = String(localized: "This frees \(size). Videos use Apple’s engine until you download it again.", table: "VideoEngine")
        alert.addButton(withTitle: String(localized: "Remove", table: "VideoEngine"))
        alert.addButton(withTitle: String(localized: "Cancel", table: "VideoEngine"))
        return alert
    }
}

struct VideoEngineChoices: View {
    @ObservedObject var model: VideoEngineRowModel
    let reopen: @MainActor () throws -> Void
    let confirm: (NSAlert) -> Bool
    @State private var restartFailed = false

    var body: some View {
        VideoChoiceRow(title: String(localized: "Apple’s engine", table: "VideoEngine", bundle: model.bundle), isOn: model.choice == .apple, isEnabled: true) {
            model.choose(.apple)
        } line: {
            Self.lineView(VideoEngineRowModel.Line(text: String(localized: "Plays MOV, MP4, M4V and the other formats macOS supports.", table: "VideoEngine", bundle: model.bundle)))
                .fixedSize(horizontal: false, vertical: true)
        } control: {
            EmptyView()
        }
        .settingsAnchor(.videoEngine)
        VideoChoiceRow(title: String(localized: "MacLens’s engine", table: "VideoEngine", bundle: model.bundle), isOn: model.choice == .maclens, isEnabled: model.row.radioEnabled) {
            model.choose(.maclens)
        } line: {
            Group {
                if restartFailed {
                    ErrorLine(Text("MacLens could not restart. Quit MacLens and open it again.", tableName: "VideoEngine", bundle: model.bundle))
                } else {
                    Self.lineView(model.row.line)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } control: {
            control(model.row)
        }
    }

    @ViewBuilder static func lineView(_ line: VideoEngineRowModel.Line) -> some View {
        if line.isFailure {
            ErrorLine(Text(line.text))
        } else {
            Text(line.text).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func control(_ row: VideoEngineRowModel.Row) -> some View {
        switch row.control {
        case .download:
            Button { run { await model.download() } } label: { Text("Download", tableName: "VideoEngine", bundle: model.bundle) }
                .accessibilityLabel(Text("Download MacLens’s engine", tableName: "VideoEngine", bundle: model.bundle))
        case .reading:
            ProgressView().controlSize(.small)
            cancel
        case .bar(let fraction):
            bar(fraction).frame(width: 120).accessibilityLabel(row.line.text)
            cancel
        case .installing:
            ProgressView().controlSize(.small)
        case .remove:
            remove
        case .update:
            Button { run { await model.update() } } label: { Text("Update", tableName: "VideoEngine", bundle: model.bundle) }
            remove
        case .restart:
            Button { restart() } label: { Text("Restart Now", tableName: "VideoEngine", bundle: model.bundle) }
        case .tryAgain:
            if model.isRetrying { ProgressView().controlSize(.small) }
            Button { run { await model.tryAgain() } } label: { Text("Try Again", tableName: "VideoEngine", bundle: model.bundle) }
                .disabled(model.isRetrying)
        }
    }

    @ViewBuilder private func bar(_ fraction: Double?) -> some View {
        if let fraction {
            ProgressView(value: fraction)
        } else {
            ProgressView().progressViewStyle(.linear)
        }
    }

    private var cancel: some View {
        Button { run { await model.cancel() } } label: { Text("Cancel", tableName: "VideoEngine", bundle: model.bundle) }
    }

    private var remove: some View {
        Button {
            if confirm(VideoPaneSections.removeAlert(freeing: model.bytes)) { run { await model.remove() } }
        } label: {
            Text("Remove…", tableName: "VideoEngine", bundle: model.bundle)
        }
    }

    private func run(_ action: @escaping () async -> Void) {
        Task { await action() }
    }

    private func restart() {
        restartFailed = Relaunch.failed(reopen)
    }
}

private struct VideoChoiceRow<Line: View, Control: View>: View {
    let title: String
    let isOn: Bool
    let isEnabled: Bool
    let action: () -> Void
    @ViewBuilder let line: Line
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                RadioRow(title: title, isOn: isOn, isEnabled: isEnabled, action: action).fixedSize()
                line.padding(.leading, 20)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) { control }
        }
    }
}
