import SwiftUI

struct ViewerPane: View {
    let defaults: UserDefaults

    static let sections: [OptionSection] = [
        OptionSection(header: Text("Zoom", tableName: "Settings"), rows: [
            .toggle(item: .enlargesSmallPictures, ZoomOptions.enlargesSmallPictures, Text("Zoom to fit enlarges small images", tableName: "Settings")),
            .toggle(item: .zoomOutPastFit, ZoomOptions.noZoomBelowFit, Text("Allow zooming out past the window size", tableName: "Settings"), inverted: true),
            .toggle(item: .resetsZoom, ZoomOptions.resetsOnPictureChange, Text("Reset zoom when the image changes", tableName: "Settings")),
            .slider(item: .zoomSpeed, ZoomOptions.speed, Text("Zoom speed", tableName: "Settings"), in: 0.1...1.5, step: 0.05, format: SliderFormat.decimals),
            .slider(item: .zoomStep, ZoomOptions.step, Text("Zoom step", tableName: "Settings"), in: 5...100, step: 5, format: SliderFormat.percent),
            .toggle(item: .animatesZoom, ZoomOptions.animates, Text("Animate zooming", tableName: "Settings")),
            .toggle(item: .zoomPercentage, ZoomOptions.showsPercentage, Text("Show the zoom percentage", tableName: "Settings")),
            .toggle(item: .navigator, ZoomOptions.showsNavigator, Text("Show the navigator when zoomed in", tableName: "Settings")),
            .toggle(item: .sharpPixels, ZoomOptions.sharpPixels, Text("Show pixels sharply when zoomed in", tableName: "Settings")),
            .choice(item: .fitMode, ZoomOptions.fit, Text("Fit", tableName: "Settings"), FitMode.allCases.map { ($0, Text(verbatim: $0.title)) }),
        ]),
        OptionSection(header: Text("Background", tableName: "ViewTools"), rows: [
            .choice(item: .background, ViewToolsOptions.background, Text("Background", tableName: "ViewTools"), PictureBackground.allCases.map { ($0, $0.name) }),
            .toggle(item: .fillsPictureOnly, ViewToolsOptions.backgroundFillsPictureOnly, Text("Fill only the image’s area", tableName: "Settings")),
            .toggle(item: .checkerboardOnlyBehindTransparency, ViewToolsOptions.checkerboardOnlyBehindTransparency, Text("Show Checkerboard Only Behind Transparent Pictures", tableName: "Settings")),
        ]),
        OptionSection(header: Text("Live Photos", tableName: "Settings"), rows: [
            .toggle(item: .autoplayMotionPhotos, PlaybackOptions.autoplayMotionPhotos, Text("Autoplay Live Photos and motion photos", tableName: "Settings")),
        ]),
    ]

    var body: some View { OptionForm(sections: Self.sections, defaults: defaults) }
}
