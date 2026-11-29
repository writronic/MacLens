import AppKit
import Foundation
import MacLensInterface

struct SaveRequest {
    let folder: URL?
    let name: String
    let formats: [PictureFormat]
    let format: PictureFormat
    let quality: Double
    let estimate: @MainActor (PictureFormat, Double) async -> Int?
}

struct SaveChoice: Equatable {
    let url: URL
    let format: PictureFormat
    let quality: Double
}

@MainActor
final class SaveFormatAccessory: NSObject {
    static let width: CGFloat = 480
    private static let snap = 0.02

    let view = NSView()
    private(set) var format: PictureFormat
    private(set) var quality: Double
    private let start: Double
    private(set) var running: Task<Void, Never>?
    private weak var panel: NSSavePanel?
    private let formats: [PictureFormat]
    private let estimate: @MainActor (PictureFormat, Double) async -> Int?
    let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
    let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    let size = NSTextField(labelWithString: "")
    private let busy = NSProgressIndicator()
    let grid = NSGridView()
    private var queued: (PictureFormat, Double)?
    private var closed = false

    init(panel: NSSavePanel, request: SaveRequest) {
        self.panel = panel
        formats = request.formats
        format = request.format
        quality = request.quality
        start = request.quality
        estimate = request.estimate
        super.init()
        let formatLabel = NSTextField(labelWithString: String(localized: "Format:", table: "Edit"))
        let qualityLabel = NSTextField(labelWithString: String(localized: "Quality:", table: "Edit"))
        let sizeLabel = NSTextField(labelWithString: String(localized: "File Size:", table: "Edit"))
        let least = Self.caption(String(localized: "Least", table: "Edit"))
        let best = Self.caption(String(localized: "Best", table: "Edit"))
        let ends = NSStackView(views: [least, best])
        ends.orientation = .horizontal
        ends.distribution = .equalSpacing
        let scale = NSStackView(views: [slider, ends])
        scale.orientation = .vertical
        scale.alignment = .leading
        scale.spacing = 0
        let value = NSStackView(views: [size, busy])
        value.orientation = .horizontal
        value.spacing = 6
        grid.addRow(with: [formatLabel, popUp])
        grid.addRow(with: [qualityLabel, scale])
        grid.addRow(with: [sizeLabel, value])
        popUp.addItems(withTitles: formats.map(SaveNaming.title(of:)))
        popUp.selectItem(at: formats.firstIndex(of: format) ?? 0)
        popUp.target = self
        popUp.action = #selector(formatChanged)
        popUp.setAccessibilityLabel(formatLabel.stringValue)
        slider.doubleValue = quality
        slider.isContinuous = false
        slider.target = self
        slider.action = #selector(qualityChanged)
        slider.setAccessibilityLabel(qualityLabel.stringValue)
        slider.setAccessibilityValueDescription(quality.formatted(.percent.precision(.fractionLength(0))))
        size.setAccessibilityLabel(sizeLabel.stringValue)
        busy.style = .spinning
        busy.controlSize = .small
        busy.isDisplayedWhenStopped = false
        busy.setAccessibilityLabel(sizeLabel.stringValue)
        build(labels: [formatLabel, qualityLabel, sizeLabel], ends: ends)
        apply(format)
        refreshSize()
    }

    func close() {
        closed = true
        queued = nil
        running?.cancel()
    }

    var showsQuality: Bool { !grid.row(at: 1).isHidden }

    @objc private func formatChanged() {
        guard formats.indices.contains(popUp.indexOfSelectedItem) else { return }
        apply(formats[popUp.indexOfSelectedItem])
        refreshSize()
    }

    @objc private func qualityChanged() {
        quality = abs(slider.doubleValue - start) <= Self.snap ? start : slider.doubleValue
        slider.setAccessibilityValueDescription(quality.formatted(.percent.precision(.fractionLength(0))))
        refreshSize()
    }

    private func apply(_ next: PictureFormat) {
        format = next
        if let type = SaveNaming.type(of: next) { panel?.allowedContentTypes = [type] }
        if let panel { panel.nameFieldStringValue = SaveNaming.name(panel.nameFieldStringValue, as: next) }
        grid.row(at: 1).isHidden = !SaveNaming.hasQuality(next)
        resize()
    }

    private func build(labels: [NSTextField], ends: NSView) {
        view.addSubview(grid)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.rowAlignment = .firstBaseline
        popUp.translatesAutoresizingMaskIntoConstraints = false
        slider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            popUp.widthAnchor.constraint(equalToConstant: 160),
            slider.widthAnchor.constraint(equalToConstant: 240),
            ends.widthAnchor.constraint(equalTo: slider.widthAnchor),
        ])
        for label in labels { label.alignment = .right }
    }

    private func resize() {
        grid.layoutSubtreeIfNeeded()
        view.setFrameSize(NSSize(width: Self.width, height: grid.fittingSize.height + 32))
    }

    private func refreshSize() {
        queued = (format, quality)
        size.stringValue = ""
        busy.startAnimation(nil)
        guard running == nil, !closed else { return }
        running = Task { await drain() }
    }

    private func drain() async {
        while let (format, quality) = queued, !closed {
            queued = nil
            let bytes = await estimate(format, quality)
            guard queued == nil, !closed else { continue }
            size.stringValue = bytes.map { Int64($0).formatted(.byteCount(style: .file)) } ?? ""
            size.setAccessibilityValue(size.stringValue)
            busy.stopAnimation(nil)
        }
        running = nil
    }

    private static func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }

    static func present(_ request: SaveRequest, on window: NSWindow?) async -> SaveChoice? {
        let panel = NSSavePanel()
        panel.directoryURL = request.folder
        panel.nameFieldStringValue = request.name
        panel.canCreateDirectories = true
        let accessory = SaveFormatAccessory(panel: panel, request: request)
        panel.accessoryView = accessory.view
        defer { accessory.close() }
        let reply: NSApplication.ModalResponse
        if let window {
            reply = await withCheckedContinuation { done in panel.beginSheetModal(for: window) { done.resume(returning: $0) } }
        } else {
            reply = panel.runModal()
        }
        guard reply == .OK, let url = panel.url else { return nil }
        return SaveChoice(url: url, format: accessory.format, quality: accessory.quality)
    }
}
