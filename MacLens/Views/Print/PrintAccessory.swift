import AppKit
import Foundation

final class PrintAccessory: NSViewController, NSPrintPanelAccessorizing, NSTextFieldDelegate {
    enum Metrics {
        static let labelColumn: CGFloat = 190
        static let columnGap: CGFloat = 8
        static let rowGap: CGFloat = 6
        static let groupGap: CGFloat = 6
        static let choiceGap: CGFloat = 2
        static let side: CGFloat = 16
        static let edge: CGFloat = 18
        static let field = CGSize(width: 44, height: 24)
        static let pull: CGFloat = 4000
    }

    let job: PrintJob
    let autoRotate = NSButton(checkboxWithTitle: String(localized: "Auto Rotate", table: "Print"), target: nil, action: nil)
    let scaleToFit = NSButton(radioButtonWithTitle: String(localized: "Scale to Fit:", table: "Print"), target: nil, action: nil)
    let printEntireImage = NSButton(radioButtonWithTitle: String(localized: "Print Entire Image", table: "Print"), target: nil, action: nil)
    let fillEntirePaper = NSButton(radioButtonWithTitle: String(localized: "Fill Entire Paper", table: "Print"), target: nil, action: nil)
    let stretchToFillPage = NSButton(radioButtonWithTitle: String(localized: "Stretch to Fill Page", table: "Print"), target: nil, action: nil)
    let actualSize = NSButton(radioButtonWithTitle: String(localized: "Actual Size", table: "Print"), target: nil, action: nil)
    let blackAndWhite = NSButton(checkboxWithTitle: String(localized: "Black & White", table: "Print"), target: nil, action: nil)
    let top = NSTextField()
    let bottom = NSTextField()
    let left = NSTextField()
    let right = NSTextField()
    @objc private(set) dynamic var revision = 0
    private(set) var graying: Task<Void, Never>?
    private var fit: PrintChoices.Scale

    @objc class var keyPathsForValuesAffectingLocalizedSummaryItems: Set<String> { ["revision"] }

    init(job: PrintJob) {
        self.job = job
        fit = job.choices.scale == .fillEntirePaper ? .fillEntirePaper : .printEntireImage
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "MacLens", table: "Print")
    }

    required init?(coder: NSCoder) { nil }

    private var marginFields: [(field: NSTextField, keyPath: WritableKeyPath<PrintChoices, Double>)] {
        [(top, \.top), (bottom, \.bottom), (left, \.left), (right, \.right)]
    }

    private var scaleButtons: [(button: NSButton, scale: PrintChoices.Scale)] {
        [(printEntireImage, .printEntireImage), (fillEntirePaper, .fillEntirePaper), (stretchToFillPage, .stretchToFillPage), (actualSize, .actualSize)]
    }

    override func loadView() {
        for button in [autoRotate, blackAndWhite, scaleToFit, printEntireImage, fillEntirePaper, stretchToFillPage, actualSize] {
            button.target = self
            button.action = #selector(buttonChanged)
        }
        let fits = NSStackView(views: [printEntireImage, fillEntirePaper])
        fits.orientation = .vertical
        fits.alignment = .leading
        fits.spacing = Metrics.choiceGap
        let none = NSGridCell.emptyContentView
        let grid = NSGridView(views: [
            [autoRotate, blackAndWhite, none, none],
            [scaleToFit, fits, none, none],
            [stretchToFillPage, none, none, none],
            [actualSize, none, none, none],
            [NSTextField(labelWithString: String(localized: "Margins:", table: "Print"))] + marginRow(String(localized: "Top", table: "Print"), top),
            [none] + marginRow(String(localized: "Bottom", table: "Print"), bottom),
            [none] + marginRow(String(localized: "Left", table: "Print"), left),
            [none] + marginRow(String(localized: "Right", table: "Print"), right),
        ])
        for row in [0, 1] { grid.mergeCells(inHorizontalRange: NSRange(location: 1, length: 3), verticalRange: NSRange(location: row, length: 1)) }
        for row in [2, 3] { grid.mergeCells(inHorizontalRange: NSRange(location: 0, length: 4), verticalRange: NSRange(location: row, length: 1)) }
        grid.rowSpacing = Metrics.rowGap
        grid.columnSpacing = Metrics.columnGap
        grid.column(at: 0).width = Metrics.labelColumn
        for row in [1, 4] { grid.row(at: row).topPadding = Metrics.groupGap }
        grid.row(at: 1).yPlacement = .top
        for row in 4...7 { grid.row(at: row).rowAlignment = .firstBaseline }
        grid.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(grid)
        let pull = container.widthAnchor.constraint(equalToConstant: Metrics.pull)
        pull.priority = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.fittingSizeCompression.rawValue - 1)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Metrics.side),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -Metrics.side),
            grid.topAnchor.constraint(equalTo: container.topAnchor, constant: Metrics.edge),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -Metrics.edge),
            pull,
        ])
        view = container
        showButtons()
        showMargins()
        container.setFrameSize(container.fittingSize)
    }

    private func marginRow(_ title: String, _ field: NSTextField) -> [NSView] {
        field.target = self
        field.action = #selector(marginChanged)
        field.delegate = self
        field.isContinuous = true
        field.setAccessibilityLabel(title)
        NSLayoutConstraint.activate([field.widthAnchor.constraint(equalToConstant: Metrics.field.width), field.heightAnchor.constraint(equalToConstant: Metrics.field.height)])
        return [NSTextField(labelWithString: title), field, NSTextField(labelWithString: MeasurementFormatter().string(from: UnitLength.millimeters))]
    }

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        [
            summary(String(localized: "Auto Rotate", table: "Print"), job.choices.autoRotate),
            summary(String(localized: "Black & White", table: "Print"), job.choices.blackAndWhite),
            [.itemName: String(localized: "MacLens", table: "Print"), .itemDescription: scaleButtons.first { $0.scale == job.choices.scale }?.button.title ?? ""],
        ]
    }

    private func summary(_ name: String, _ isOn: Bool) -> [NSPrintPanel.AccessorySummaryKey: String] {
        [.itemName: name, .itemDescription: isOn ? String(localized: "On", table: "Print") : String(localized: "Off", table: "Print")]
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> { ["revision"] }

    @objc private func buttonChanged(_ sender: NSButton) {
        switch sender {
        case autoRotate:
            job.choices.autoRotate = sender.state == .on
            turnPaper()
        case blackAndWhite:
            job.choices.blackAndWhite = sender.state == .on
            if job.choices.blackAndWhite { makeGray() }
        case scaleToFit:
            job.choices.scale = fit
        default:
            guard let scale = scaleButtons.first(where: { $0.button === sender })?.scale else { return }
            job.choices.scale = scale
            if scale == .printEntireImage || scale == .fillEntirePaper { fit = scale }
        }
        showButtons()
        revision += 1
    }

    @objc private func marginChanged(_ sender: NSTextField) {
        guard let keyPath = marginFields.first(where: { $0.field === sender })?.keyPath,
              let value = try? Double(sender.stringValue, format: .number) else { return }
        job.choices[keyPath: keyPath] = min(max(value, PrintChoices.margins.lowerBound), PrintChoices.margins.upperBound)
        revision += 1
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        showMargins()
    }

    private func makeGray() {
        graying = Task { [self] in
            await job.makeGray()
            revision += 1
        }
    }

    private func turnPaper() {
        guard let info = representedObject as? NSPrintInfo else { return }
        info.orientation = job.choices.isLandscape(for: job.pictureSize) ? .landscape : .portrait
    }

    private func showButtons() {
        let scale = job.choices.scale
        autoRotate.state = job.choices.autoRotate ? .on : .off
        blackAndWhite.state = job.choices.blackAndWhite ? .on : .off
        let fits = scale == .printEntireImage || scale == .fillEntirePaper
        scaleToFit.state = fits ? .on : .off
        printEntireImage.state = fit == .printEntireImage ? .on : .off
        fillEntirePaper.state = fit == .fillEntirePaper ? .on : .off
        printEntireImage.isEnabled = fits
        fillEntirePaper.isEnabled = fits
        stretchToFillPage.state = scale == .stretchToFillPage ? .on : .off
        actualSize.state = scale == .actualSize ? .on : .off
    }

    private func showMargins() {
        for (field, keyPath) in marginFields { field.stringValue = job.choices[keyPath: keyPath].formatted() }
    }
}
