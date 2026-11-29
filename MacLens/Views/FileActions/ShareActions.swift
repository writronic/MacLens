import AppKit
import Foundation
import SwiftUI

struct ShareItem: View {
    let file: URL?

    var body: some View {
        if let file {
            ShareLink(item: file)
        } else {
            ShareLink(items: [URL]()).disabled(true)
        }
    }
}

struct ShareMenuItem: View {
    let file: URL?

    var body: some View {
        if let file {
            ShareLink(item: file)
        } else {
            Button {} label: { Text(verbatim: NSSharingServicePicker(items: [URL(filePath: "/")]).standardShareMenuItem.title) }
                .disabled(true)
        }
    }
}
