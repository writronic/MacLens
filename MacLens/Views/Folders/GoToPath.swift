import Foundation

nonisolated enum GoToPath {
    static func url(for text: String, relativeTo root: URL?) -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let address = URL(string: trimmed), address.isFileURL { return address.standardizedFileURL }
        let expanded = NSString(string: trimmed).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(filePath: expanded, directoryHint: .inferFromPath).standardizedFileURL }
        return (root ?? URL.homeDirectory).appending(path: expanded, directoryHint: .inferFromPath).standardizedFileURL
    }

    static func parentAndPrefix(of text: String, relativeTo root: URL?) -> (folder: URL, leaf: String) {
        let url = url(for: text, relativeTo: root)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("/") { return (url, "") }
        return (url.deletingLastPathComponent(), url.lastPathComponent)
    }

    static func rows(for leaf: String, in children: [URL], folded: FindMatch.Index) -> [URL] {
        let query = FindMatch.fold(leaf)
        var exact: [URL] = []
        var longer: [URL] = []
        for (child, name) in zip(children, folded.folded) where name.hasPrefix(query) {
            if name == query { exact.append(child) } else { longer.append(child) }
        }
        return exact + longer
    }

    static func completed(_ text: String, with row: URL) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = trimmed.hasSuffix("/") ? trimmed : (trimmed as NSString).deletingLastPathComponent
        let head = stem.isEmpty || stem.hasSuffix("/") ? stem : stem + "/"
        return head + row.lastPathComponent + (row.hasDirectoryPath ? "/" : "")
    }
}
