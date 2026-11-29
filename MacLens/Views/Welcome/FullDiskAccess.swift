import Foundation

nonisolated enum FullDiskAccess {
    static let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    static func arguments(home: URL) -> [String] {
        ["-c", "true < \"$1\" || true < \"$2\"", "sh", "/Library/Application Support/com.apple.TCC/TCC.db", home.appending(path: "Library/Safari/Bookmarks.plist").path]
    }

    @concurrent
    static func granted() async -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = arguments(home: FileManager.default.homeDirectoryForCurrentUser)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: false)
            }
        }
    }
}
