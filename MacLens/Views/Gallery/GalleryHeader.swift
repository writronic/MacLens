import AppKit
import SwiftUI

struct GalleryHeader: View {
    @ObservedObject var viewer: ViewerModel
    let count: Int
    @Binding var size: Double

    var title: String { viewer.archiveURL?.lastPathComponent ?? viewer.folder?.lastPathComponent ?? "" }

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(nsColor: .labelColor))
            Text("\(count) images", tableName: "Gallery")
                .font(.system(size: 13))
                .foregroundColor(Color(nsColor: .secondaryLabelColor))
            Spacer(minLength: 8)
            Image(systemName: "photo")
                .font(.system(size: 14))
                .accessibilityHidden(true)
            Slider(value: $size, in: GalleryModel.gridSizes) { Text("Thumbnail Size", tableName: "Gallery") }
                .labelsHidden()
                .frame(width: 120, height: 24)
            Image(systemName: "photo")
                .font(.system(size: 20))
                .accessibilityHidden(true)
        }
        .lineLimit(1)
        .foregroundColor(Color(nsColor: .secondaryLabelColor))
        .padding(.horizontal, 20)
        .frame(height: 40)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
