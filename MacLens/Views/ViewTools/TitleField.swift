import SwiftUI

struct TitleField: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        if let heading = model.shownHeading() ?? model.windows.shownTitle {
            Availability.titleField(
                HStack(spacing: 0) {
                    Text(verbatim: heading.title).truncationMode(.middle)
                    if !heading.subtitle.isEmpty { Text(verbatim: " – \(heading.subtitle)").fixedSize() }
                }
                .lineLimit(1)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: WindowTitle.text(heading)))
            .accessibilityAddTraits(.isStaticText)
            .accessibilityIdentifier("viewerTitle")
        }
    }
}
