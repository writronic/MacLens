import SwiftUI

struct RatingSection: View {
    @ObservedObject var model: InspectorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Rating", tableName: "Inspector").font(.headline)
            RatingStars(rating: model.rating, enabled: model.canRate, rate: click)
                .padding(.leading, 120)
        }
    }

    func click(_ stars: Int) {
        if let url = model.content.url { model.rate(stars, of: url) }
    }
}

struct RatingStars: View {
    let rating: Int
    let enabled: Bool
    let rate: (Int) -> Void
    @State private var hovered: Int?
    @Environment(\.isEnabled) private var inherited

    static func showsPressed(isPressed: Bool, enabled: Bool) -> Bool { isPressed && enabled }

    static func isFilled(_ star: Int, rating: Int, hovered: Int?) -> Bool { star <= (hovered ?? rating) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                Button(InspectorAction.title(stars: star), systemImage: Self.isFilled(star, rating: rating, hovered: hovered) ? "star.fill" : "star") { rate(star) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(StarButtonStyle(enabled: enabled))
                    .font(.system(size: 16))
                    .padding(.horizontal, 1)
                    .contentShape(Rectangle())
                    .help(enabled || !inherited ? Text(verbatim: "") : Text("This format can’t store this change without saving the picture again.", tableName: "Inspector"))
                    .onHover { inside in
                        if inside, enabled {
                            hovered = star
                        } else if hovered == star {
                            hovered = nil
                        }
                    }
            }
        }
        .foregroundStyle(enabled ? HierarchicalShapeStyle.secondary : .tertiary)
        .disabled(!enabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Rating", tableName: "Inspector"))
        .accessibilityValue(rating == 0 ? "" : InspectorAction.title(stars: rating))
    }
}

private struct StarButtonStyle: ButtonStyle {
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        if RatingStars.showsPressed(isPressed: configuration.isPressed, enabled: enabled) {
            configuration.label.foregroundStyle(.primary)
        } else {
            configuration.label
        }
    }
}
