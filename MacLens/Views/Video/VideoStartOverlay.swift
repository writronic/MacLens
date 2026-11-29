import SwiftUI

struct VideoStartOverlay: View {
    static let discSide: CGFloat = 68
    static let glyphSide: CGFloat = 64

    let play: () -> Void

    var body: some View {
        Button(action: play) {
            Label {
                Text("Play", tableName: "Video")
            } icon: {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: Self.glyphSide))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: Self.discSide, height: Self.discSide)
                    .background(.black.opacity(0.45), in: Circle())
            }
            .labelStyle(.iconOnly)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }
}
