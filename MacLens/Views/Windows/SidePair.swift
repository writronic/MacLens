import CoreGraphics
import Foundation
import MacLensInterface

struct SidePartner {
    let decoded: DecodedImage
    let request: ImageRequest
}

nonisolated enum SidePair {
    struct Layout: Equatable {
        let first: CGSize
        let second: CGSize

        var size: CGSize { CGSize(width: first.width + second.width, height: first.height) }
    }

    static func partner(of index: Int, count: Int) -> Int? {
        count >= 2 ? (index + 1) % count : nil
    }

    static func last(count: Int) -> Int { max(count - 2, 0) }

    static func layout(_ first: CGSize, _ second: CGSize) -> Layout {
        let height = max(first.height, second.height)
        func scaled(_ size: CGSize) -> CGSize {
            CGSize(width: (size.width * height / max(size.height, 1)).rounded(), height: height)
        }
        return Layout(first: scaled(first), second: scaled(second))
    }

    static func names(_ first: String, _ second: String, locale: Locale = .current) -> String {
        [first, second].formatted(.list(type: .and).locale(locale))
    }
}
