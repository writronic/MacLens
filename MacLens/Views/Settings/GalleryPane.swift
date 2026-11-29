import SwiftUI

struct GalleryPane: View {
    let defaults: UserDefaults

    private static let shapes: [(GalleryOptions.Shape, Text)] = [
        (.fit, Text("Fit", tableName: "Gallery")),
        (.fill, Text("Fill", tableName: "Gallery")),
        (.square, Text("Square", tableName: "Gallery")),
        (.squareFill, Text("Square Fill", tableName: "Gallery")),
    ]

    static let sections: [OptionSection] = [
        OptionSection(header: Text("Thumbnails", tableName: "Gallery"), rows: [
            .choice(item: .galleryPosition, GalleryOptions.galleryEdge, Text("Position", tableName: "Gallery"), [
                (.top, Text("Top", tableName: "Gallery")),
                (.bottom, Text("Bottom", tableName: "Gallery")),
                (.left, Text("Left", tableName: "Gallery")),
            ]),
            .slider(item: .thumbnailSize, GalleryOptions.stripItemSize, Text("Thumbnail Size", tableName: "Gallery"), in: 40...150, step: 1, format: SliderFormat.whole),
            .slider(item: .thumbnailSpacing, GalleryOptions.stripSpacing, Text("Spacing", tableName: "Settings"), in: 0...70, step: 1, format: SliderFormat.whole),
            .choice(item: .thumbnailShape, GalleryOptions.stripShape, Text("Shape", tableName: "Gallery"), shapes),
        ]),
        OptionSection(header: Text("Contact Sheet", tableName: "Settings"), rows: [
            .slider(item: .contactSheetSize, GalleryOptions.galleryItemSize, Text("Thumbnail Size", tableName: "Gallery"), in: 50...250, step: 1, format: SliderFormat.whole),
            .slider(item: .contactSheetSpacing, GalleryOptions.gallerySpacing, Text("Spacing", tableName: "Settings"), in: 0...70, step: 1, format: SliderFormat.whole),
            .choice(item: .contactSheetShape, GalleryOptions.galleryShape, Text("Shape", tableName: "Gallery"), shapes),
            .toggle(item: .galleryHeader, GalleryOptions.showsGalleryHeader, Text("Show the header", tableName: "Settings")),
        ]),
        OptionSection(rows: [
            .toggle(item: .motionBadges, GalleryOptions.showsMotionBadges, Text("Show motion photo badges", tableName: "Settings")),
            .choice(item: .galleryWheel, GalleryOptions.galleryWheel, Text("Scroll wheel in the gallery", tableName: "Settings"), [
                (.scrolls, Text("Scrolls the Gallery", tableName: "Settings")),
                (.steps, Text("Changes Images", tableName: "Settings")),
            ]),
        ]),
    ]

    var body: some View { OptionForm(sections: Self.sections, defaults: defaults) }
}
