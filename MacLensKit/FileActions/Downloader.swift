import Foundation
import MacLensInterface

public struct Downloader: Downloading {
    public static let largest: Int64 = 8 << 30

    let configuration: URLSessionConfiguration
    let limit: Int64

    public init(configuration: URLSessionConfiguration = .ephemeral, limit: Int64 = largest) {
        self.limit = limit
        let copy = configuration.copy() as! URLSessionConfiguration
        copy.timeoutIntervalForResource = 3600
        self.configuration = copy
    }

    public func download(_ address: URL) -> AsyncThrowingStream<DownloadEvent, any Error> {
        AsyncThrowingStream { continuation in
            let session = URLSession(configuration: configuration, delegate: DownloadDelegate(continuation, limit: limit), delegateQueue: nil)
            let task = session.downloadTask(with: address)
            continuation.onTermination = { _ in task.cancel() }
            task.resume()
            session.finishTasksAndInvalidate()
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let continuation: AsyncThrowingStream<DownloadEvent, any Error>.Continuation
    private let limit: Int64

    init(_ continuation: AsyncThrowingStream<DownloadEvent, any Error>.Continuation, limit: Int64) {
        self.continuation = continuation
        self.limit = limit
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > limit || totalBytesWritten > limit {
            continuation.finish(throwing: MacLensError.tooLarge)
            downloadTask.cancel()
            return
        }
        guard (200..<300).contains(Self.status(of: downloadTask)) else { return }
        let fraction = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : nil
        continuation.yield(.progress(fraction))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = Self.status(of: downloadTask)
        guard (200..<300).contains(status) else { return continuation.finish(throwing: MacLensError(downloadStatus: status)) }
        let name = downloadTask.response?.suggestedFilename.flatMap { try? FileOperations.checked($0) } ?? "Untitled"
        do {
            let folder = try FileOperations.untitledFolder()
            let file = folder.appending(component: name)
            try FileManager.default.moveItem(at: location, to: file)
            if case .terminated = continuation.yield(.finished(file)) { try? FileManager.default.removeItem(at: folder) }
            continuation.finish()
        } catch {
            continuation.finish(throwing: MacLensError(downloading: error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        continuation.finish(throwing: error.map { MacLensError(downloading: $0) } ?? MacLensError.cannotDownload)
    }

    private static func status(of task: URLSessionTask) -> Int {
        (task.response as? HTTPURLResponse)?.statusCode ?? 200
    }
}
