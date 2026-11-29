import AppKit
import Foundation
import MacLensInterface

extension FileActionsModel {
    var favoriteFolder: URL? { viewer.documentURL?.deletingLastPathComponent() ?? viewer.folder }

    func openFavorite(_ entry: FavoriteFolders.Entry, in favorites: FavoritesModel) {
        let viewer = viewer
        recentOpening?.cancel()
        viewer.presses += 1
        viewer.stepping?.cancel()
        let press = viewer.presses
        recentOpening = Task {
            let isFolder = await viewer.lister.isFolder(entry.url)
            guard !Task.isCancelled, press == viewer.presses else { return }
            if isFolder { viewer.open(entry.url) } else { await missing(entry, in: favorites) }
        }
    }

    func addToFavorites(_ folder: URL, in favorites: FavoritesModel) async {
        guard await viewer.lister.isFolder(folder), favorites.add(folder) != nil else { return beep() }
    }

    func addFolderToFavorites(in favorites: FavoritesModel) async {
        guard !asking, let folder = await folder(startingIn: favoriteFolder ?? .homeDirectory, adding: true) else { return }
        await addToFavorites(folder, in: favorites)
    }

    private func missing(_ entry: FavoriteFolders.Entry, in favorites: FavoritesModel) async {
        let name = entry.url.lastPathComponent
        let alert = NSAlert()
        alert.messageText = String(localized: "The folder “\(name)” can’t be found.", table: "FileActions")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Remove “\(name)” from Favorites", table: "FileActions"))
        guard await question(alert) == .alertSecondButtonReturn, favorites.folders.slot(of: entry.url) == entry.slot else { return }
        favorites.remove(slot: entry.slot)
    }
}
