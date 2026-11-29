import AppKit
import Foundation
import MacLensInterface

enum PictureMenu {
    enum Item: Equatable {
        case openWith, showInFinder, copy, share, rename, duplicate, moveTo, moveToTrash, rotateLeft, rotateRight, separator
    }

    static func items(isUntitled: Bool) -> [Item] {
        let rotate: [Item] = [.separator, .rotateLeft, .rotateRight]
        if isUntitled { return [.copy, .share] + rotate }
        return [.openWith, .showInFinder, .separator, .copy, .share, .separator, .rename, .duplicate, .moveTo, .moveToTrash] + rotate
    }

    static func menu(for file: URL, actions: FileActionsModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items(isUntitled: actions.viewer.isUntitled) {
            menu.addItem(self.item(item, file, actions))
        }
        return menu
    }

    static func merged(_ picture: NSMenu, into liveText: NSMenu, dropping tags: [Int]) -> NSMenu {
        for tag in tags {
            if let item = liveText.item(withTag: tag) { liveText.removeItem(item) }
        }
        if !liveText.items.isEmpty { liveText.addItem(.separator()) }
        for item in picture.items {
            picture.removeItem(item)
            liveText.addItem(item)
        }
        return liveText
    }

    private static func item(_ item: Item, _ file: URL, _ actions: FileActionsModel) -> NSMenuItem {
        switch item {
        case .openWith: openWith(file, actions)
        case .showInFinder: GalleryMenuAction.item(String(localized: "Show in Finder", table: "FileActions")) { actions.showInFinder(file) }
        case .copy: GalleryMenuAction.item(String(localized: "Copy", table: "FileActions")) { actions.copy(file) }
        case .share: NSSharingServicePicker(items: [file]).standardShareMenuItem
        case .rename: change(String(localized: "Rename…", table: "FileActions"), actions) { Task { await actions.rename(file) } }
        case .duplicate: change(String(localized: "Duplicate", table: "FileActions"), actions) { Task { await actions.duplicate(file) } }
        case .moveTo: change(String(localized: "Move To…", table: "FileActions"), actions) { Task { await actions.moveTo(file) } }
        case .moveToTrash: change(String(localized: "Move to Trash", table: "FileActions"), actions) { actions.moveToTrash(file) }
        case .rotateLeft: turn(String(localized: "Rotate Left", table: "ViewTools"), file, actions) { actions.viewer.rotateLeft() }
        case .rotateRight: turn(String(localized: "Rotate Right", table: "ViewTools"), file, actions) { actions.viewer.rotateRight() }
        case .separator: .separator()
        }
    }

    private static func change(_ title: String, _ actions: FileActionsModel, run: @escaping () -> Void) -> NSMenuItem {
        let item = GalleryMenuAction.item(title, run: run)
        item.isEnabled = !actions.viewer.inArchive
        return item
    }

    private static func turn(_ title: String, _ file: URL, _ actions: FileActionsModel, run: @escaping () -> Void) -> NSMenuItem {
        let item = GalleryMenuAction.item(title, run: run)
        item.isEnabled = !actions.viewer.lister.isVideo(file)
        return item
    }

    private static func openWith(_ file: URL, _ actions: FileActionsModel) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Open With", table: "FileActions"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        item.submenu = submenu
        let ready = actions.isShown(file) ? actions.apps : []
        fill(submenu, with: ready, for: file, actions)
        if ready.isEmpty {
            Task {
                let found = await actions.apps(of: file)
                if !found.isEmpty { fill(submenu, with: found, for: file, actions) }
            }
        }
        return item
    }

    private static func fill(_ menu: NSMenu, with apps: [OpenWith.App], for file: URL, _ actions: FileActionsModel) {
        menu.removeAllItems()
        for app in apps {
            let row = GalleryMenuAction.item(app.title) { actions.open(file, with: app.url) }
            row.image = OpenWithIcons.shared.image(for: app)
            menu.addItem(row)
        }
        if !apps.isEmpty { menu.addItem(.separator()) }
        menu.addItem(GalleryMenuAction.item(String(localized: "Other…", table: "FileActions")) { actions.openWithOther(file) })
    }
}
