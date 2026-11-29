import AppKit
import CoreGraphics

final class PrintJob {
    let picture: CGImage
    let dpi: CGSize?
    var choices: PrintChoices
    private var gray: CGImage?

    init(picture: CGImage, dpi: CGSize?, choices: PrintChoices) {
        self.picture = picture
        self.dpi = dpi
        self.choices = choices
    }

    var pictureSize: CGSize { CGSize(width: picture.width, height: picture.height) }

    var layout: PrintLayout { PrintLayout(picture: pictureSize, dpi: dpi, scale: choices.scale) }

    func makeGray() async {
        if gray == nil { gray = await GrayPicture.made(from: picture) }
    }

    func printed() -> CGImage {
        guard choices.blackAndWhite else { return picture }
        if gray == nil { gray = GrayPicture.copy(of: picture) }
        return gray ?? picture
    }
}

final class PrintPictureView: NSView {
    let job: PrintJob

    init(job: PrintJob, paper: CGSize) {
        self.job = job
        super.init(frame: CGRect(origin: .zero, size: paper))
    }

    required init?(coder: NSCoder) { nil }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: 1)
        if let info = NSPrintOperation.current?.printInfo {
            if job.choices.autoRotate { info.orientation = job.choices.isLandscape(for: job.pictureSize) ? .landscape : .portrait }
            setFrameSize(info.paperSize)
        }
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect { bounds }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let printable = job.choices.printable(on: bounds.size)
        let scaling = NSPrintOperation.current?.printInfo.scalingFactor ?? 1
        context.saveGState()
        context.clip(to: printable)
        context.interpolationQuality = .high
        context.draw(job.printed(), in: job.layout.drawRect(in: printable, scaling: scaling))
        context.restoreGState()
    }
}
