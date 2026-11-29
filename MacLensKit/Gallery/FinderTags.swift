import Darwin
import Foundation

enum FinderTags {
    struct Tag: Equatable {
        let name: String
        let color: Int
    }

    static let attribute = "com.apple.metadata:_kMDItemUserTags"

    static func tags(of url: URL) -> [Tag] {
        let path = url.path(percentEncoded: false)
        let length = getxattr(path, attribute, nil, 0, 0, 0)
        guard length > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: length)
        let read = getxattr(path, attribute, &bytes, length, 0, 0)
        guard read > 0,
              let entries = try? PropertyListSerialization.propertyList(from: Data(bytes.prefix(read)), format: nil) as? [String]
        else { return [] }
        return entries.map { entry in
            guard let cut = entry.lastIndex(of: "\n"), let color = Int(entry[entry.index(after: cut)...]) else {
                return Tag(name: entry, color: 0)
            }
            return Tag(name: String(entry[..<cut]), color: color)
        }
    }

    static func colors(of url: URL) -> [Int] {
        tags(of: url).map(\.color).filter { (1...7).contains($0) }
    }
}
