import SwiftUI

struct MouseTrackpadPane: View {
    let defaults: UserDefaults

    static let sections: [OptionSection] = [
        OptionSection(rows: [
            .choice(item: .doubleClick, ZoomOptions.doubleClick, Text("Double-click", tableName: "Settings"), [
                (.zoomToFit, Text("Zoom to Fit", tableName: "Zoom")),
                (.fitOrActualSize, Text("Switch Between Fit and Actual Size", tableName: "Settings")),
                (.fullScreen, Text("Enter Full Screen", tableName: "Settings")),
                (.nothing, Text("Do Nothing", tableName: "Settings")),
            ]),
            .choice(item: .scrolling, KeymapOptions.scrolling, Text("Scrolling", tableName: "Settings"), [
                (.automatic, Text("Automatic", tableName: "Settings")),
                (.trackpad, Text("Trackpad", tableName: "Settings")),
                (.mouseWheel, Text("Mouse Wheel", tableName: "Settings")),
            ]),
        ]),
    ]

    var body: some View { OptionForm(sections: Self.sections, defaults: defaults) }
}
