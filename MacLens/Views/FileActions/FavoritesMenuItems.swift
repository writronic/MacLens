import SwiftUI

struct FavoritesMenuRows: Equatable {
    let slots: [FavoriteFolders.Entry]
    let target: URL?
    let removable: Int?
    let canAdd: Bool
    let canAddFolder: Bool

    init(list: FavoriteFolders, target: URL?) {
        slots = list.entries
        self.target = target
        removable = target.flatMap { list.slot(of: $0) }
        canAdd = target != nil && removable == nil && !list.isFull
        canAddFolder = !list.isFull
    }
}

struct FavoritesMenuItems: View {
    @ObservedObject var favorites: FavoritesModel
    @FocusedObject private var menu: FileMenu?

    var body: some View {
        let _ = SubmenuParent.favorites.enable(menu?.actions != nil)
        Menu {
            if let actions = menu?.actions {
                Live(actions: actions, favorites: favorites, target: actions.favoriteFolder)
            } else {
                Idle(favorites: favorites)
            }
        } label: {
            Text("Favorites", tableName: "FileActions")
        }
    }

    struct Idle: View {
        @ObservedObject var favorites: FavoritesModel

        var body: some View {
            let rows = FavoritesMenuRows(list: favorites.folders, target: nil)
            ForEach(rows.slots, id: \.slot) { entry in
                Button {} label: { Text(verbatim: entry.url.lastPathComponent) }
                    .shortcut(.favorite(entry.slot))
                    .disabled(true)
            }
            if !rows.slots.isEmpty { Divider() }
            Button {} label: { Text("Add Folder to Favorites…", tableName: "FileActions") }
                .disabled(true)
        }
    }

    struct Live: View {
        let actions: FileActionsModel
        @ObservedObject var favorites: FavoritesModel
        let target: URL?

        var body: some View {
            let rows = FavoritesMenuRows(list: favorites.folders, target: target)
            ForEach(rows.slots, id: \.slot) { entry in
                Button { actions.openFavorite(entry, in: favorites) } label: { Text(verbatim: entry.url.lastPathComponent) }
                    .shortcut(.favorite(entry.slot))
            }
            if !rows.slots.isEmpty || rows.target != nil { Divider() }
            if let target = rows.target {
                let name = target.lastPathComponent
                Button { Task { await actions.addToFavorites(target, in: favorites) } } label: {
                    Text("Add “\(name)” to Favorites", tableName: "FileActions")
                }
                .disabled(!rows.canAdd)
                if let slot = rows.removable {
                    Button { favorites.remove(slot: slot) } label: { Text("Remove “\(name)” from Favorites", tableName: "FileActions") }
                }
            }
            Button { Task { await actions.addFolderToFavorites(in: favorites) } } label: {
                Text("Add Folder to Favorites…", tableName: "FileActions")
            }
            .disabled(!rows.canAddFolder)
        }
    }
}
