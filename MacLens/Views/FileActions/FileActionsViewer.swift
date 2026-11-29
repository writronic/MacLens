import Combine
import Foundation
import MacLensInterface

struct FileActionsViewerState {
    var echoes: [String: String] = [:]
    var untitled: String?
    var onlyCopy: URL?
    var adopt: @MainActor (URL) -> Void = { _ in }
    var progressTitle: String?
    var download: AnyCancellable?
    let transforms = TransformUndo()
}

extension ViewerModel {
    var isUntitled: Bool { fileActions.untitled != nil }
    var holdsOnlyCopy: Bool { isUntitled && fileActions.onlyCopy == current }

    func adoptUntitled(_ file: URL) {
        fileActions.adopt(file)
    }

    func openUntitled(_ file: URL, title: String, onlyCopy: Bool = false) {
        guard !asksToLeave({ self.openUntitled(file, title: title, onlyCopy: onlyCopy) }) else { return }
        endDownload()
        presses += 1
        stepping?.cancel()
        showUntitled(file, title: title, onlyCopy: onlyCopy)
    }

    func startDownload(_ events: AsyncThrowingStream<DownloadEvent, any Error>, name: String) {
        endDownload()
        presses += 1
        stepping?.cancel()
        startLoading()
        showProgress(nil)
        let running = Task { [weak self] in
            var percent: Double?
            do {
                for try await event in events {
                    guard let self, !Task.isCancelled else { return }
                    switch event {
                    case .progress(let fraction):
                        let rounded = fraction.map { ($0 * 100).rounded() }
                        if rounded != percent {
                            percent = rounded
                            showProgress(fraction)
                        }
                    case .finished(let file):
                        return land(file)
                    }
                }
                throw MacLensError.cannotDownload
            } catch {
                guard let self, !Task.isCancelled else { return }
                fail(.download, URL(filePath: name), error as? MacLensError ?? .cannotDownload)
                endDownload()
            }
        }
        fileActions.download = AnyCancellable { running.cancel() }
    }

    func stopDownload() {
        guard fileActions.download != nil else { return }
        if case .loading = content { content = settled }
        endDownload()
    }

    func endDownload() {
        guard fileActions.progressTitle != nil else { return }
        if fileActions.download == nil { opening?.cancel() }
        fileActions.download = nil
        clearProgress()
    }

    private func showProgress(_ fraction: Double?) {
        if let fraction {
            let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
            fileActions.progressTitle = String(localized: "Downloading… \(percent)", table: "FileActions")
        } else {
            fileActions.progressTitle = String(localized: "Downloading…", table: "FileActions")
        }
        retitle()
    }

    private func clearProgress() {
        if fileActions.download == nil, fileActions.progressTitle != nil { fileActions.progressTitle = nil }
        retitle()
    }

    private func land(_ file: URL) {
        fileActions.download = nil
        let title = file.lastPathComponent
        guard !asksToLeave({ [weak self] in self?.openUntitled(file, title: title) }) else { return clearProgress() }
        showUntitled(file, title: title, onlyCopy: false)
    }

    private func showUntitled(_ file: URL, title: String, onlyCopy: Bool) {
        opened += 1
        opening?.cancel()
        loading?.cancel()
        startLoading()
        opening = Task {
            let request = ImageRequest(url: file, fitting: reading?.box, colorSpace: reading?.colorSpace, dynamicRange: reading?.dynamicRange ?? .standard)
            kept = [file]
            await cache.keep([request], for: windows.id)
            let decoded: DecodedImage
            let size: Int64?
            do {
                async let bytes = Self.fileSize(of: file)
                decoded = try await cache.load(request)
                size = await bytes
            } catch {
                if !Task.isCancelled, !files.isEmpty {
                    let window = keptWindow()
                    kept = Set(window.map(\.url))
                    await cache.keep(window, for: windows.id)
                }
                fail(.file, file, error)
                resumeAfterFailedOpen()
                if !Task.isCancelled { clearProgress() }
                return
            }
            guard !Task.isCancelled else { return }
            loading?.cancel()
            watching?.cancel()
            watching = nil
            dropRefresh()
            fileActions.untitled = title
            fileActions.onlyCopy = onlyCopy ? file : nil
            leaveArchive()
            folder = nil
            folders.chosen = nil
            files = [file]
            index = 0
            page = 0
            pageCount = 1
            resetOrientation()
            showPicture(decoded, request: request, fileSize: size)
            history.record(file, untitled: title)
            clearProgress()
            if Self.mayHavePages(file), let preview = try? await cache.preview(file), !Task.isCancelled {
                pageCount = preview.pageCount
                retitle()
            }
        }
    }
}
