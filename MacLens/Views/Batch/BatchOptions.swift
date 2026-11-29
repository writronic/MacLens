import Foundation
import MacLensInterface

nonisolated enum BatchOptions {
    static let choices = Option<Data>("batchChoices", Data())
    static let showsProgressInDock = Option<Bool>("showsBatchProgressInDock", true)
}

nonisolated struct BatchChoices: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case original, percentage, width, height, widthAndHeight
    }

    static let thumbnailLimit = 7

    var mode = Mode.percentage
    var percent = 50.0
    var width = 1920
    var height = 1080
    var keepsAspect = true
    var format: String?
    var usesQuality = false
    var quality = 80
    var compression = BatchCompression.none
    var thumbnails: [BatchThumbnailSet] = []

    static func decoded(_ data: Data) -> BatchChoices {
        (try? JSONDecoder().decode(BatchChoices.self, from: data)) ?? BatchChoices()
    }

    var resize: BatchResize {
        switch mode {
        case .original: .original
        case .percentage: .percent(percent)
        case .width: .width(width)
        case .height: .height(height)
        case .widthAndHeight: .size(width: width, height: height, keepsAspect: keepsAspect)
        }
    }

    static func defaultPercent(at index: Int, of count: Int) -> Double {
        count <= 1 ? 30 : 80 - 60 * Double(index) / Double(count - 1)
    }

    static func defaultSets(_ count: Int, folderName: (Int) -> String) -> [BatchThumbnailSet] {
        (0..<count).map { index in
            let percent = defaultPercent(at: index, of: count)
            return BatchThumbnailSet(folder: folderName(Int(percent)), resize: .percent(percent))
        }
    }

    mutating func setThumbnailCount(_ count: Int, folderName: (Int) -> String) {
        let count = min(max(count, 0), Self.thumbnailLimit)
        if count < thumbnails.count {
            thumbnails.removeLast(thumbnails.count - count)
        } else if thumbnails == Self.defaultSets(thumbnails.count, folderName: folderName) {
            thumbnails = Self.defaultSets(count, folderName: folderName)
        } else {
            thumbnails += Self.defaultSets(count, folderName: folderName)[thumbnails.count...]
        }
    }
}

nonisolated extension BatchResize {
    var isPositive: Bool {
        switch self {
        case .original: true
        case .percent(let value): value > 0
        case .width(let value), .height(let value): value > 0
        case .size(let width, let height, _): width > 0 && height > 0
        }
    }
}

nonisolated extension BatchThumbnailSet {
    var hasSafeFolder: Bool {
        let name = folder.trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains(":")
    }

    var mode: BatchChoices.Mode {
        switch resize {
        case .width: .width
        case .height: .height
        default: .percentage
        }
    }

    var value: Double {
        switch resize {
        case .percent(let value): value
        case .width(let value), .height(let value): Double(value)
        default: 0
        }
    }

    func with(mode: BatchChoices.Mode, value: Double) -> BatchThumbnailSet {
        var set = self
        switch mode {
        case .width, .height:
            guard let pixels = Int(exactly: value.rounded()) else { return self }
            set.resize = mode == .width ? .width(pixels) : .height(pixels)
        default: set.resize = .percent(value)
        }
        return set
    }
}
