import Combine
import SwiftUI

struct InspectorToolsItems: View {
    @ObservedObject private var panel = InspectorPanel.shared
    private let sheetShows: Bool

    init(sheetShows: Bool) {
        self.sheetShows = sheetShows
    }

    var body: some View {
        Divider()
        Button { panel.toggle() } label: { Text(panel.toggleTitle) }
            .shortcut(.showInspector)
        RatingItems(panel: panel, model: panel.model)
            .disabled(sheetShows)
        RemoveMetadataButton(model: panel.model)
            .disabled(sheetShows)
    }
}

struct RatingItems: View {
    let panel: InspectorPanel
    @ObservedObject var model: InspectorModel

    var selection: Binding<Int> {
        Binding(get: { model.rating }, set: { panel.rate($0, in: model.followed, window: model.followedWindow) })
    }

    var body: some View {
        Menu {
            Picker(selection: selection) {
                ForEach(0...5, id: \.self) { Text(InspectorAction.title(stars: $0)).tag($0) }
            } label: {
                Text("Rating", tableName: "Inspector")
            }
            .pickerStyle(.inline)
        } label: {
            Text("Rating", tableName: "Inspector")
        }
        .disabled(!model.canRate)
    }
}

final class RatingParent {
    static let shared = RatingParent(model: InspectorPanel.shared.model)

    private let model: InspectorModel
    private var sheetShows = false
    private var refreshing: Task<Void, Never>?
    private var watching: AnyCancellable?

    private init(model: InspectorModel) {
        self.model = model
        watching = model.objectWillChange.sink { [weak self] _ in self?.schedule() }
    }

    func sheet(shows: Bool) {
        sheetShows = shows
        refresh()
    }

    private func schedule() {
        guard refreshing == nil else { return }
        refreshing = Task { [weak self] in self?.refresh() }
    }

    private func refresh() {
        refreshing = nil
        SubmenuParent.rating.enable(!sheetShows && model.canRate)
    }
}
