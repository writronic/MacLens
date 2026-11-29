import Foundation

nonisolated enum GalleryOptions {
    nonisolated enum Edge: String, Sendable {
        case bottom, top, left
    }

    nonisolated enum Shape: String, Sendable {
        case fit, fill, square, squareFill
    }

    nonisolated enum Wheel: String, Sendable {
        case scrolls, steps
    }

    static let galleryEdge = Option<Edge>("galleryEdge", .left)
    static let stripItemSizes: ClosedRange<Double> = 40...150
    static let stripItemSize = Option<Double>("stripItemSize", 76, in: stripItemSizes)
    static let galleryItemSize = Option<Double>("galleryItemSize", 150, in: 50...250)
    static let stripSpacing = Option<Double>("stripSpacing", 25, in: 0...70)
    static let gallerySpacing = Option<Double>("gallerySpacing", 20, in: 0...70)
    static let stripShape = Option<Shape>("stripShape", .fill)
    static let galleryShape = Option<Shape>("galleryShape", .squareFill)
    static let showsGalleryHeader = Option<Bool>("showsGalleryHeader", true)
    static let showsMotionBadges = Option<Bool>("showsMotionBadges", false)
    static let galleryWheel = Option<Wheel>("galleryWheel", .scrolls)
    static let showsThumbnails = Option<Bool>("showsThumbnails", false)
    static let sidebarWidths: ClosedRange<Double> = 150...400
    static let sidebarWidth = Option<Double>("sidebarWidth", 205, in: sidebarWidths)
}
