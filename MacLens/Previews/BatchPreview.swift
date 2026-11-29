import Foundation
import MacLensInterface
import SwiftUI

nonisolated struct PreviewBatchResizer: BatchResizing {
    let lines: Int
    let finishes: Bool

    func run(_ job: BatchJob) -> BatchRun {
        let (events, sink) = AsyncStream.makeStream(of: BatchEvent.self)
        for (index, file) in job.files.prefix(lines).enumerated() {
            let failed = index == 8
            sink.yield(.wrote(BatchLine(
                source: file, output: failed ? nil : file, thumbnailSet: nil, oldBytes: failed ? nil : 4_300_000,
                newBytes: failed ? nil : 1_100_000, failure: failed ? .damaged : nil
            )))
        }
        if finishes {
            sink.yield(.finished(cancelled: false))
            sink.finish()
        }
        return BatchRun(events: events) {
            sink.yield(.finished(cancelled: true))
            sink.finish()
        }
    }
}

private struct BatchPreviewHost: View {
    @StateObject private var model: BatchModel
    private let files: Int
    private let starts: Bool

    init(files: Int, lines: Int, finishes: Bool, starts: Bool) {
        let output = URL(filePath: "/Pictures/Trip/Batch Resize", directoryHint: .isDirectory)
        _model = StateObject(wrappedValue: BatchModel(
            resizer: PreviewBatchResizer(lines: lines, finishes: finishes), lister: PreviewFolderLister(),
            loader: PreviewImageCache(), formats: [.png, .jpeg, .heic], defaults: UserDefaults(suiteName: "com.writronic.maclens.preview") ?? .standard,
            panels: BatchModel.Panels(files: { [] }, folders: { [] }, output: { output }, alert: { _, _ in }, reveal: { _ in })
        ))
        self.files = files
        self.starts = starts
    }

    var body: some View {
        BatchView(model: model, close: {})
            .task {
                guard files > 0 else { return }
                model.add((1...files).map { URL(filePath: "/Pictures/Trip/IMG_\($0).jpg") })
                model.chooseOutput()
                if starts { model.start() }
            }
    }
}

#Preview("Empty") { BatchPreviewHost(files: 0, lines: 0, finishes: false, starts: false) }

#Preview("Ready") { BatchPreviewHost(files: 42, lines: 0, finishes: false, starts: false) }

#Preview("Running") { BatchPreviewHost(files: 42, lines: 12, finishes: false, starts: true) }

#Preview("Finished") { BatchPreviewHost(files: 42, lines: 42, finishes: true, starts: true) }
