import AppKit
import SwiftUI

@MainActor
final class ColorSampler {
    typealias Pick = @MainActor () async -> NSColor?

    private let pick: Pick
    private let pasteboard: NSPasteboard
    private var isSampling = false

    init(pick: @escaping Pick = { await NSColorSampler().sample() }, pasteboard: NSPasteboard = .general) {
        self.pick = pick
        self.pasteboard = pasteboard
    }

    func run(show: (String) -> Void) async {
        guard !isSampling else { return }
        isSampling = true
        defer { isSampling = false }
        guard let color = await pick() else { return }
        guard let hex = Self.hex(color) else {
            NSSound.beep()
            return
        }
        pasteboard.clearContents()
        pasteboard.setString(hex, forType: .string)
        show(String(localized: "Copied \(hex)", table: "Edit"))
    }

    static func hex(_ color: NSColor) -> String? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
    }
}

struct SampleColorItem: View {
    let model: ViewerModel?
    private let enabled: Bool
    @State private var sampler = ColorSampler()

    init(model: ViewerModel?) {
        self.model = model
        enabled = model?.hasPicture == true
    }

    var body: some View {
        Button { sample() } label: { Text("Sample Color", tableName: "Edit") }
            .disabled(!enabled)
    }

    private func sample() {
        guard let messages = model?.messages else { return }
        let sampler = sampler
        Task { await sampler.run { messages.show($0) } }
    }
}
