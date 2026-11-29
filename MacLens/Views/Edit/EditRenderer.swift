import CoreGraphics
import MacLensInterface
import os

@MainActor
final class EditRenderer {
    enum Kind {
        case screen, full
    }

    private static let log = Logger(subsystem: "com.writronic.maclens", category: "edit")

    private var screen: PictureEdit?
    private var full: PictureEdit?
    private var stops = 0
    private(set) var running: Task<Void, Never>?
    private let render: @MainActor (PictureEdit, Kind) async throws -> CGImage
    private let show: @MainActor (CGImage, PictureEdit, Kind) -> Void

    init(render: @escaping @MainActor (PictureEdit, Kind) async throws -> CGImage, show: @escaping @MainActor (CGImage, PictureEdit, Kind) -> Void) {
        self.render = render
        self.show = show
    }

    func ask(_ edit: PictureEdit) {
        screen = edit
        full = edit
        start()
    }

    func askLive(_ edit: PictureEdit) {
        screen = edit
        full = nil
        start()
    }

    func askFull(_ edit: PictureEdit) {
        full = edit
        start()
    }

    func stop() {
        screen = nil
        full = nil
        stops += 1
    }

    private func start() {
        guard running == nil else { return }
        running = Task { await drain() }
    }

    private func drain() async {
        while let (edit, kind) = next() {
            let started = stops
            do {
                let image = try await render(edit, kind)
                if started == stops, kind == .screen || screen == nil { show(image, edit, kind) }
            } catch {
                Self.log.error("Could not render the edited picture: \(String(describing: error), privacy: .public)")
            }
        }
        running = nil
    }

    private func next() -> (PictureEdit, Kind)? {
        if let edit = screen {
            screen = nil
            return (edit, .screen)
        }
        if let edit = full {
            full = nil
            return (edit, .full)
        }
        return nil
    }
}
