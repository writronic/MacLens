import Foundation

struct InspectorViewerState {
    final class OwnWrites {
        var dates: [String: Task<Date?, Never>] = [:]
    }

    let ownWrites = OwnWrites()
    var fileDate: @MainActor (URL) async -> Date? = InspectorViewerState.modified

    @concurrent private static func modified(_ url: URL) async -> Date? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return try? fresh.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

extension ViewerModel {
    static func current(files: [URL], index: Int) -> URL? { files.indices.contains(index) ? files[index] : nil }

    var current: URL? { Self.current(files: files, index: index) }

    func showsUntitled(_ url: URL) -> Bool { isUntitled && current == url }

    func noteOwnWrite(_ url: URL) {
        let read = inspector.fileDate
        inspector.ownWrites.dates[url.standardizedFileURL.path] = Task { await read(url) }
    }

    func ownWriteEchoes(among urls: some Sequence<URL>) async -> [String: Task<Date?, Never>] {
        let read = inspector.fileDate
        var echoes: [String: Task<Date?, Never>] = [:]
        for url in urls {
            let path = url.standardizedFileURL.path
            guard echoes[path] == nil, let note = inspector.ownWrites.dates[path], let noted = await note.value, await read(url) == noted else { continue }
            echoes[path] = note
        }
        return echoes
    }

    func takeOwnWrite(_ url: URL, among echoes: [String: Task<Date?, Never>]) -> Bool {
        let path = url.standardizedFileURL.path
        guard let note = echoes[path], inspector.ownWrites.dates[path] == note else { return false }
        inspector.ownWrites.dates[path] = nil
        return true
    }
}
