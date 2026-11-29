import MacLensInterface
import SwiftUI

struct FolderCommands: Commands {
    let favorites: FavoritesModel
    @FocusedObject private var menu: ViewerMenu?
    @FocusedObject private var find: FindModel?
    @FocusedObject private var archiveSteps: ArchiveSteps?

    private var cropping: Bool { model?.isCropping == true }

    private var model: ViewerModel? { menu?.model }

    var body: some Commands {
        let _ = SubmenuParent.sortBy.enable(model?.canSort == true)
        let _ = SubmenuParent.find.enable(find != nil)
        CommandGroup(replacing: .textEditing) {
            Menu {
                Button { find?.focus() } label: { Text("Find…", tableName: "Folders") }
                    .shortcut(.find)
                    .disabled(find == nil)
            } label: {
                Text("Find", tableName: "Folders")
            }
        }
        CommandMenu(Text("Go", tableName: "Folders")) {
            Button { model?.goBack() } label: { Text("Back", tableName: "Folders") }
                .shortcut(.back)
                .disabled(model?.canGoBack != true || cropping)
            Button { model?.goForward() } label: { Text("Forward", tableName: "Folders") }
                .shortcut(.forward)
                .disabled(model?.canGoForward != true || cropping)
            Divider()
            NavigationItems(model: model, steps: archiveSteps)
            Divider()
            Button { model?.randomItem() } label: { Text("Random Item", tableName: "Folders") }
                .shortcut(.randomItem)
                .disabled(model?.canRandomItem != true || cropping)
            Button { model?.goToItem() } label: { Text("Go to Item…", tableName: "Folders") }
                .shortcut(.goToItem)
                .disabled(model?.canGoToItem != true)
            RecentGoItems()
            Divider()
            FavoritesMenuItems(favorites: favorites)
            Divider()
            Button { model?.goToFolder() } label: { Text("Go to Folder…", tableName: "Folders") }
                .shortcut(.goToFolder)
                .disabled(model == nil || cropping)
        }
        CommandGroup(before: .toolbar) {
            Toggle(isOn: Binding(get: { model?.includesSubfolders ?? false }, set: { model?.setIncludesSubfolders($0) })) {
                Text("Include Subfolders", tableName: "Folders")
            }
            .disabled(model == nil)
            Menu {
                ForEach(SortKey.allCases, id: \.self) { key in
                    Toggle(isOn: Binding(get: { model?.order.key == key }, set: { _ in model?.sort(by: key) })) { Self.title(key) }
                        .disabled(model?.canSort(by: key) != true)
                }
                Divider()
                Toggle(isOn: Binding(get: { model?.order.ascending == true }, set: { _ in model?.sort(ascending: true) })) {
                    Text("Ascending", tableName: "Folders")
                }
                Toggle(isOn: Binding(get: { model?.order.ascending == false }, set: { _ in model?.sort(ascending: false) })) {
                    Text("Descending", tableName: "Folders")
                }
            } label: {
                Text("Sort By", tableName: "Folders")
            }
            .disabled(model?.canSort != true)
            Divider()
        }
    }

    private static func title(_ key: SortKey) -> Text {
        switch key {
        case .name: Text("Name", tableName: "Folders")
        case .kind: Text("Kind", tableName: "Folders")
        case .size: Text("Size", tableName: "Folders")
        case .dateCreated: Text("Date Created", tableName: "Folders")
        case .dateModified: Text("Date Modified", tableName: "Folders")
        case .dateLastOpened: Text("Date Last Opened", tableName: "Folders")
        case .dateCaptured: Text("Date Captured", tableName: "Folders")
        case .random: Text("Random", tableName: "Folders")
        }
    }
}
