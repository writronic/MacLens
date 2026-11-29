import AppKit
import Combine
import CoreGraphics
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

final class Printing: NSObject {
    struct Shown {
        let url: URL
        let page: Int
        let name: String
        let edit: PictureEdit
        let cache: any ImageCaching
        let editor: any PictureEditing
        let window: NSWindow
    }

    private let metadata: any MetadataEditing
    private let defaults: UserDefaults
    var chooseFile: @MainActor (String, NSWindow) async -> URL? = Printing.savePanel
    var runSheet: @MainActor (NSPrintOperation, NSWindow, Printing) -> Void = { operation, window, printing in
        operation.runModal(for: window, delegate: printing, didRun: #selector(Printing.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }
    var showAlert: @MainActor (NSAlert, NSWindow) -> Void = { alert, window in alert.beginSheetModal(for: window) }
    private(set) var working: Task<Void, Never>?
    private var job: PrintJob?
    private var busy = false
    private var committed = false
    private var closing: AnyCancellable?

    var saving: Task<Void, Never>? { committed ? working : nil }

    init(metadata: any MetadataEditing, defaults: UserDefaults = .standard) {
        self.metadata = metadata
        self.defaults = defaults
    }

    static func canPrint(_ viewer: ViewerModel?) -> Bool { viewer?.hasPicture == true }

    static func picture(
        url: URL, page: Int, edit: PictureEdit, cache: any ImageLoading, editor: any PictureEditing
    ) async throws -> CGImage {
        let decoded = try await cache.load(ImageRequest(url: url, page: page))
        return try await editor.render(decoded.image, sourceSize: decoded.pixelSize, edit: edit)
    }

    static func info(for choices: PrintChoices, picture: CGSize, base: NSPrintInfo = .shared) -> NSPrintInfo {
        let info = base.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.leftMargin = 0
        info.rightMargin = 0
        info.topMargin = 0
        info.bottomMargin = 0
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        if let name = choices.printer, let printer = NSPrinter(name: name) { info.printer = printer }
        if let paper = choices.paper { info.paperName = NSPrinter.PaperName(paper) }
        info.orientation = choices.isLandscape(for: picture) ? .landscape : .portrait
        return info
    }

    static func writePDF(_ job: PrintJob, info: NSPrintInfo, to url: URL) throws {
        let spool = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: spool) }
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = spool
        let operation = NSPrintOperation(view: PrintPictureView(job: job, paper: info.paperSize), printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run() else { throw CocoaError(.fileWriteUnknown) }
        try Data(contentsOf: spool, options: .mappedIfSafe).write(to: url, options: .atomic)
    }

    func operation(for job: PrintJob, named name: String, info: NSPrintInfo) -> NSPrintOperation {
        let operation = NSPrintOperation(view: PrintPictureView(job: job, paper: info.paperSize), printInfo: info)
        operation.jobTitle = name
        operation.showsPrintPanel = PrintSettingsOptions.showsPrintPanel.read(defaults)
        let panel = operation.printPanel
        panel.options = [.showsCopies, .showsPaperSize, .showsOrientation, .showsScaling, .showsPreview]
        panel.jobStyleHint = .photo
        panel.addAccessoryController(PrintAccessory(job: job))
        return operation
    }

    func printPicture(viewer: ViewerModel, edit: EditModel) {
        guard let shown = shown(viewer: viewer, edit: edit) else { return }
        busy = true
        let preparing = Task { [self] in
            do {
                let job = try await makeJob(for: shown)
                guard !Task.isCancelled else { return }
                closing = nil
                self.job = job
                let info = Self.info(for: job.choices, picture: job.pictureSize)
                runSheet(operation(for: job, named: shown.name, info: info), shown.window, self)
            } catch {
                guard !Task.isCancelled else { return }
                finish()
                showAlert(Self.openAlert(named: shown.url.lastPathComponent, error: error), shown.window)
            }
        }
        working = preparing
        closing = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: shown.window).sink { [weak self] _ in
            preparing.cancel()
            self?.finish()
        }
    }

    func exportPDF(viewer: ViewerModel, edit: EditModel) {
        guard let shown = shown(viewer: viewer, edit: edit) else { return }
        busy = true
        working = Task { [self] in
            defer { finish() }
            guard let url = await chooseFile(shown.name + ".pdf", shown.window) else { return }
            committed = true
            let job: PrintJob
            do {
                job = try await makeJob(for: shown)
            } catch {
                return showAlert(Self.openAlert(named: shown.url.lastPathComponent, error: error), shown.window)
            }
            do {
                try Self.writePDF(job, info: Self.info(for: job.choices, picture: job.pictureSize), to: url)
            } catch {
                showAlert(Self.saveAlert(error), shown.window)
            }
        }
    }

    @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        defer { finish() }
        guard success, var choices = job?.choices else { return }
        let info = operation.printInfo
        choices.printer = info.printer.name
        choices.paper = info.paperName?.rawValue
        choices.landscape = info.orientation == .landscape
        choices.store(in: defaults)
    }

    static func openAlert(named name: String, error: any Error) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "MacLens can’t open “\(name)”.")
        alert.informativeText = (error as? MacLensError ?? .cannotOpen).reason(folder: false)
        return alert
    }

    static func saveAlert(_ error: any Error) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "The PDF couldn’t be saved.", table: "Print")
        if error.hasNoRoom { alert.informativeText = MacLensError.diskFull.reason(folder: false) }
        return alert
    }

    private func shown(viewer: ViewerModel, edit: EditModel) -> Shown? {
        guard !busy, case .picture(_, let request) = viewer.content, let window = edit.window else { return nil }
        return Shown(
            url: request.url, page: request.page,
            name: viewer.fileActions.untitled ?? request.url.deletingPathExtension().lastPathComponent,
            edit: edit.turnedEdit(), cache: viewer.cache, editor: edit.editor, window: window
        )
    }

    private func makeJob(for shown: Shown) async throws -> PrintJob {
        let picture = try await Self.picture(url: shown.url, page: shown.page, edit: shown.edit, cache: shown.cache, editor: shown.editor)
        let dpi = (try? await metadata.info(for: shown.url))?.dpi
        let job = PrintJob(
            picture: picture,
            dpi: shown.edit.quarterTurns % 2 == 1 ? dpi.map { CGSize(width: $0.height, height: $0.width) } : dpi,
            choices: PrintChoices.stored(in: defaults)
        )
        if job.choices.blackAndWhite { await job.makeGray() }
        return job
    }

    private func finish() {
        busy = false
        committed = false
        job = nil
        closing = nil
    }

    private static func savePanel(name: String, window: NSWindow) async -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = name
        let reply = await withCheckedContinuation { done in panel.beginSheetModal(for: window) { done.resume(returning: $0) } }
        return reply == .OK ? panel.url : nil
    }
}
