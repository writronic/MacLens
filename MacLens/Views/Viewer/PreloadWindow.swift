import CoreGraphics
import Foundation
import MacLensInterface

nonisolated enum PreloadWindow {
    static let defaultCount = 10

    static func split(_ preloading: Int) -> (ahead: Int, behind: Int) {
        let ahead = preloading == 0 ? 0 : max(1, (preloading * 7 + 5) / 10)
        return (ahead, preloading - ahead)
    }

    static func indexes(around index: Int, count: Int, forward: Bool, preloading: Int = defaultCount) -> [Int] {
        let (ahead, behind) = split(preloading)
        let step = forward ? 1 : -1
        var offsets = ahead > 0 ? [step] : []
        for distance in stride(from: 1, through: max(ahead - 1, behind), by: 1) {
            if distance <= behind { offsets.append(-step * distance) }
            if distance < ahead { offsets.append(step * (distance + 1)) }
        }
        var seen: Set<Int> = [index]
        return offsets.map { (($0 + index) % count + count) % count }.filter { seen.insert($0).inserted }
    }

    static func requests(_ files: [URL], at index: Int, page: Int = 0, pageCount: Int = 1, forward: Bool, box: CGSize?, colorSpace: CGColorSpace?, dynamicRange: ImageDynamicRange = .standard, partner: Int? = nil, fullSize: Bool = true, preloading: Int = defaultCount) -> [ImageRequest] {
        guard files.indices.contains(index) else { return [] }
        func fit(_ file: Int, _ page: Int = 0) -> ImageRequest {
            ImageRequest(url: files[file], page: page, fitting: box, colorSpace: colorSpace, dynamicRange: dynamicRange)
        }
        let turns = preloading == 0 ? [] : (forward ? [page + 1, page - 1] : [page - 1, page + 1]).filter { (0..<pageCount).contains($0) }
        var list = [fit(index, page)] + turns.map { fit(index, $0) } + indexes(around: index, count: files.count, forward: forward, preloading: preloading).map { fit($0) }
        let full = ImageRequest(url: files[index], page: page, colorSpace: colorSpace)
        list.insert(full, at: min(2, list.count))
        var fulls = [full]
        var shown = [list[0]]
        if let partner {
            let partnerFull = ImageRequest(url: files[partner], colorSpace: colorSpace)
            let pair = [fit(partner), full, partnerFull]
            list = [list[0]] + pair + list.dropFirst().filter { !pair.contains($0) }
            fulls.append(partnerFull)
            shown.append(pair[0])
        }
        var seen: Set<ImageRequest> = []
        let kept = Array(list.filter { seen.insert($0).inserted }.prefix(max(preloading, partner == nil ? 0 : 1) + (partner == nil ? 2 : 3)))
        return fullSize ? kept : kept.filter { !fulls.contains($0) || shown.contains($0) }
    }
}
