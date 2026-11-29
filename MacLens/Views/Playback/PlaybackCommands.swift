import Foundation
import SwiftUI

struct SlideshowItems: View {
    let slideshow: SlideshowModel?
    @AppStorage(PlaybackOptions.slideshowInterval.key) private var interval = PlaybackOptions.slideshowInterval.fallback

    static func name(of seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .wide))
    }

    var body: some View {
        Button { slideshow?.toggle() } label: { Text("Slideshow", tableName: "Playback") }
            .shortcut(.slideshow)
            .disabled(slideshow?.canToggle != true)
        Menu {
            Picker(selection: $interval) {
                ForEach(PlaybackOptions.presets, id: \.self) { Text(verbatim: Self.name(of: $0)).tag($0) }
            } label: {
                Text("Slideshow Interval", tableName: "Playback")
            }
            .pickerStyle(.inline)
        } label: {
            Text("Slideshow Interval", tableName: "Playback")
        }
    }
}

struct PlaybackCommands: Commands {
    @FocusedObject private var slideshow: SlideshowModel?

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            SlideshowItems(slideshow: slideshow)
        }
    }
}
