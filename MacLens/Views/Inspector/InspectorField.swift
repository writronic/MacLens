import AppKit
import Combine
import Foundation
import SwiftUI

nonisolated struct FieldDraft: Equatable {
    var text: String
    private(set) var base: String

    init(_ shown: String) {
        text = shown
        base = shown
    }

    mutating func commit(_ send: (String) -> Bool) {
        guard text != base else { return }
        if send(text) { base = text } else { text = base }
    }

    mutating func revert() { text = base }

    mutating func adopt(_ shown: String) {
        if text == base { text = shown }
        base = shown
    }
}

struct InspectorField: View {
    let label: String
    let shown: String
    let prompt: String
    let axis: Axis
    let commits: PassthroughSubject<Void, Never>
    let send: (String) -> Bool
    @State private var draft: FieldDraft
    @FocusState private var focused: Bool

    init(label: String, shown: String, prompt: String = "", axis: Axis = .horizontal, commits: PassthroughSubject<Void, Never>, send: @escaping (String) -> Bool) {
        self.label = label
        self.shown = shown
        self.prompt = prompt
        self.axis = axis
        self.commits = commits
        self.send = send
        _draft = State(initialValue: FieldDraft(shown))
    }

    var body: some View {
        TextField(label, text: $draft.text, prompt: Text(prompt), axis: axis)
            .lineLimit(axis == .vertical ? 3...3 : 1...1)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onSubmit(commit)
            .onExitCommand { draft.revert() }
            .onChange(of: focused) { if !$0 { commit() } }
            .onChange(of: shown) { draft.adopt($0) }
            .onDisappear(perform: commit)
            .onReceive(commits) { _ in commit() }
            .accessibilityLabel(label)
    }

    private func commit() { draft.commit(send) }
}

struct InspectorDatePicker: View {
    let label: String
    let date: Date
    let send: (Date) -> Void

    var body: some View {
        DatePicker(label, selection: Binding(get: { date }, set: { send($0) }), displayedComponents: [.date, .hourAndMinute])
            .datePickerStyle(.stepperField)
            .labelsHidden()
    }
}

struct InspectorDateAdd: View {
    let label: String
    let prompt: String
    let seed: Date
    let send: (Date) -> Void
    @State private var editing = false
    @State private var focusSeen = false
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            InspectorDatePicker(label: label, date: seed, send: send)
                .focused($focused)
                .onAppear { focused = true }
                .onChange(of: focused) { gained in
                    if gained { focusSeen = true } else if focusSeen { editing = false }
                }
                .onExitCommand { editing = false }
        } else {
            Button { editing = true } label: {
                Text(prompt)
                    .foregroundStyle(Color(nsColor: .placeholderTextColor))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(prompt)
        }
    }
}

struct InspectorEditRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(InspectorFormat.label(label))
                .foregroundStyle(.secondary)
                .frame(width: 112, alignment: .trailing)
                .accessibilityHidden(true)
            control.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct InspectorEditable: ViewModifier {
    let enabled: Bool
    @Environment(\.isEnabled) private var inherited

    func body(content: Content) -> some View {
        content
            .help(enabled || !inherited ? Text(verbatim: "") : Text("This format can’t store this change without saving the picture again.", tableName: "Inspector"))
            .disabled(!enabled)
    }
}

extension View {
    func inspectorEditable(_ enabled: Bool) -> some View { modifier(InspectorEditable(enabled: enabled)) }
}
