import Combine
import Foundation

@MainActor
final class FavoritesModel: ObservableObject {
    static let key = "favoriteFolders"

    @Published private(set) var folders: FavoriteFolders
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        folders = FavoriteFolders(json: defaults.string(forKey: Self.key))
    }

    @discardableResult
    func add(_ folder: URL) -> Int? {
        var next = folders
        guard let slot = next.add(folder) else { return nil }
        store(next)
        return slot
    }

    func remove(slot: Int) {
        var next = folders
        if next.remove(slot: slot) { store(next) }
    }

    private func store(_ next: FavoriteFolders) {
        guard next != folders else { return }
        folders = next
        defaults.set(next.json, forKey: Self.key)
    }
}
