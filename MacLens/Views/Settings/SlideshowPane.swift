import Foundation
import SwiftUI

struct SlideshowPane: View {
    let defaults: UserDefaults

    nonisolated static func seconds(_ value: Double) -> String {
        Duration.seconds(value).formatted(.units(allowed: [.seconds], width: .narrow))
    }

    static let sections: [OptionSection] = [
        OptionSection(rows: [
            .slider(item: .slideshowDuration, PlaybackOptions.slideshowInterval, Text("Duration", tableName: "Settings"), in: 1...120, step: 1, format: Self.seconds),
        ]),
    ]

    var body: some View { OptionForm(sections: Self.sections, defaults: defaults) }
}
