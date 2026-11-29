import CoreServices
import Foundation
import ImageIO
import MacLensInterface
import os
import UniformTypeIdentifiers

extension FolderLister {
    struct Listed {
        let url: URL
        let path: [String]
        let source: URL

        init(url: URL, path: [String], source: URL? = nil) {
            self.url = url
            self.path = path
            self.source = source ?? url
        }
    }

    private struct Capture {
        let modified: Date?
        let date: Date
    }

    private static let captures = OSAllocatedUnfairLock<[URL: Capture]>(initialState: [:])

    private static let exifDate = Date.ParseStrategy(
        format: "\(year: .defaultDigits):\(month: .twoDigits):\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
        timeZone: .current
    )

    static func ordered(
        _ items: [Listed], by order: FolderOrder, width: Int = max(1, ProcessInfo.processInfo.activeProcessorCount / 2),
        capture: @escaping @Sendable (URL) -> Date = { FolderLister.captured($0) },
        kind: (URL) -> String = { (try? $0.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription ?? "" }
    ) async throws -> [URL] {
        let ascending: [URL]
        switch order.key {
        case .name:
            ascending = sort(items, keys: [Int](repeating: 0, count: items.count))
        case .kind:
            var known: [UTType: String] = [:]
            let kinds = try read(items) { item in
                guard let type = value(item.source, .contentTypeKey)?.contentType else { return kind(item.source) }
                if let seen = known[type] { return seen }
                let named = kind(item.source)
                known[type] = named
                return named
            }
            let ranks = Dictionary(uniqueKeysWithValues: Set(kinds).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.enumerated().map { ($0.element, $0.offset) })
            ascending = sort(items, keys: kinds.map { ranks[$0] ?? 0 })
        case .size:
            ascending = sort(items, keys: try read(items) { value($0.source, .fileSizeKey)?.fileSize ?? 0 })
        case .dateCreated:
            ascending = sort(items, keys: try read(items) { value($0.source, .creationDateKey)?.creationDate ?? .distantPast })
        case .dateModified:
            ascending = sort(items, keys: try read(items) { value($0.source, .contentModificationDateKey)?.contentModificationDate ?? .distantPast })
        case .dateLastOpened:
            ascending = sort(items, keys: try read(items) { lastOpened($0.url) })
        case .dateCaptured:
            ascending = sort(items, keys: try await dates(of: items, width: width, capture))
        case .random:
            ascending = sort(items, keys: items.map { item in
                var hasher = Hasher()
                hasher.combine(order.seed)
                hasher.combine(item.path)
                return hasher.finalize()
            })
        }
        return order.ascending ? ascending : ascending.reversed()
    }

    static func prefetched(for key: SortKey) -> [URLResourceKey] {
        switch key {
        case .size: [.fileSizeKey]
        case .dateCreated: [.creationDateKey]
        case .dateModified: [.contentModificationDateKey]
        case .name, .kind, .dateLastOpened, .dateCaptured, .random: []
        }
    }

    private static func read<Key>(_ items: [Listed], _ key: (Listed) -> Key) throws -> [Key] {
        try items.map {
            try Task.checkCancellation()
            return key($0)
        }
    }

    private static func dates(of items: [Listed], width: Int, _ capture: @escaping @Sendable (URL) -> Date) async throws -> [Date] {
        let urls = items.map(\.url)
        let lanes = max(1, min(width, urls.count))
        return try await withThrowingTaskGroup(of: [(Int, Date)].self) { group in
            for lane in 0..<lanes {
                group.addTask {
                    try stride(from: lane, to: urls.count, by: lanes).map { position in
                        try Task.checkCancellation()
                        return (position, capture(urls[position]))
                    }
                }
            }
            var dates = [Date](repeating: .distantPast, count: urls.count)
            for try await read in group {
                for (position, date) in read { dates[position] = date }
            }
            return dates
        }
    }

    private static func sort<Key: Comparable>(_ items: [Listed], keys: [Key]) -> [URL] {
        items.indices.sorted { left, right in
            if keys[left] != keys[right] { return keys[left] < keys[right] }
            switch compare(items[left].path, items[right].path) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return items[left].url.path < items[right].url.path
            }
        }.map { items[$0].url }
    }

    static func compare(_ left: [String], _ right: [String]) -> ComparisonResult {
        for (one, other) in zip(left, right) {
            let result = one.localizedStandardCompare(other)
            if result != .orderedSame { return result }
        }
        return left.count == right.count ? .orderedSame : left.count < right.count ? .orderedAscending : .orderedDescending
    }

    private static func value(_ url: URL, _ key: URLResourceKey) -> URLResourceValues? {
        try? url.resourceValues(forKeys: [key])
    }

    private static func spotlight(_ url: URL, _ attribute: CFString) -> Date? {
        MDItemCreateWithURL(nil, url as CFURL).flatMap { MDItemCopyAttribute($0, attribute) as? Date }
    }

    private static func lastOpened(_ url: URL) -> Date {
        spotlight(url, kMDItemLastUsedDate) ?? .distantPast
    }

    static func captured(_ url: URL, dataless: (URL) -> Bool = ThumbnailLoader.isDataless) -> Date {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
        let modified = values?.contentModificationDate
        if let hit = captures.withLock({ $0[url] }), hit.modified == modified { return hit.date }
        if dataless(url) { return spotlight(url, kMDItemContentCreationDate) ?? values?.creationDate ?? .distantPast }
        let date = exif(url) ?? embedded(url) ?? values?.creationDate ?? .distantPast
        captures.withLock { $0[url] = Capture(modified: modified, date: date) }
        return date
    }

    private static func exif(_ url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        return try? Date(text, strategy: exifDate)
    }

    private static func embedded(_ url: URL) -> Date? {
        let properties: [CFString: Any]?
        switch ImageLoader.ownFormat(url) {
        case .raw: properties = try? ExifBytes.capture(at: url)
        case .x3f: properties = (try? RawPreview.x3fJPEG(at: url)).flatMap { try? ExifBytes.capture(in: $0) }
        default: return nil
        }
        guard let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        return try? Date(text, strategy: exifDate)
    }
}
