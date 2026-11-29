import Foundation

nonisolated enum FindMatch {
    struct Index: Sendable {
        let folded: [String]

        init(names: [String]) { folded = names.map(FindMatch.fold) }
    }

    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    static func fold(_ text: String) -> String { text.folding(options: options, locale: nil) }

    @concurrent static func index(_ files: [URL]) async -> Index { Index(names: files.map(\.lastPathComponent)) }

    static func matches(_ query: String, in index: Index) -> [Int] {
        guard !query.allSatisfy(\.isWhitespace) else { return [] }
        let query = fold(query)
        var scored: [(position: Int, score: Int)] = []
        for (position, name) in index.folded.enumerated() {
            let score = name == query ? 100 : name.hasPrefix(query) ? 50 : name.contains(query) ? 25 : 0
            if score > 0 { scored.append((position, score)) }
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.position < $1.position }.map(\.position)
    }

    static func highlighted(_ name: String, _ query: String) -> AttributedString {
        var text = AttributedString(name)
        if let found = name.range(of: query, options: options), let run = Range(found, in: text) {
            text[run].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}
