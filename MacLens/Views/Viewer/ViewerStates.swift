import AppKit
import MacLensInterface
import SwiftUI

struct EmptyViewerView: View {
    @ObservedObject var model: ViewerModel
    @EnvironmentObject private var actions: FileActionsModel
    var keymaps = StoredKeymap.shared
    var targeted = false

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Drag an image here or choose Open.")
                .foregroundStyle(.secondary)
            StartButtons(model: model, actions: actions, keymaps: keymaps)
        }
        .padding(.horizontal, 32)
        .frame(width: 520, height: 320)
        .overlay { DropBox(targeted: targeted) }
    }
}

struct DropBox: View {
    let targeted: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 18)
            .strokeBorder(
                targeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                style: StrokeStyle(lineWidth: targeted ? 3 : 2, dash: [8, 6])
            )
            .accessibilityHidden(true)
    }
}

struct DropRing: View {
    let targeted: Bool

    var body: some View {
        Rectangle()
            .strokeBorder(targeted ? Color.accentColor : .clear, lineWidth: 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct LoadingView: View {
    @State private var revealed: Bool

    init(revealed: Bool = false) {
        _revealed = State(initialValue: revealed)
    }

    var body: some View {
        ProgressView()
            .opacity(revealed ? 1 : 0)
            .accessibilityLabel("Loading")
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                revealed = true
            }
    }
}

struct SlowStepSign: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 0.6 : 1)
            .overlay {
                if shown {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Loading")
                        .allowsHitTesting(false)
                }
            }
    }
}

struct EmptyFolderView: View {
    @ObservedObject var model: ViewerModel
    let name: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo")
                .resizable()
                .scaledToFit()
                .frame(width: 80, height: 64)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("No Images")
                    .font(.title3.weight(.semibold))
                Text("“\(name)” has no images MacLens can open.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            Button("Open…") { model.choose() }
                .keyboardShortcut(.defaultAction)
        }
        .padding()
    }
}

struct CannotOpenView: View {
    let name: String
    let error: MacLensError

    var body: some View {
        VStack(spacing: 6) {
            Text("MacLens can’t open “\(name)”.")
                .font(.title3.weight(.semibold))
            Text(error.reason(folder: false))
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding()
        .accessibilityElement(children: .combine)
    }
}
