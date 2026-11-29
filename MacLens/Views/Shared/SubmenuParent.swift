import AppKit
import Foundation

@MainActor
final class SubmenuParent: NSObject {
    static let sortBy = SubmenuParent(String(localized: "Sort By", table: "Folders"))
    static let find = SubmenuParent(String(localized: "Find", table: "Folders"))
    static let favorites = SubmenuParent(String(localized: "Favorites", table: "FileActions"))
    static let rotation = SubmenuParent(String(localized: "Rotation", table: "ViewTools"))
    static let rating = SubmenuParent(String(localized: "Rating", table: "Inspector"))
    static let openRecent = SubmenuParent(String(localized: "Open Recent", table: "FileActions"))
    static let openWith = SubmenuParent(String(localized: "Open With", table: "FileActions"))
    static let wallpaperOptions = SubmenuParent(String(localized: "Wallpaper Options", table: "DesktopPicture"))

    private struct Hold {
        weak var item: NSMenuItem?
        let watch: NSKeyValueObservation
    }

    private let title: String
    private var enabled = false
    private var holds: [Hold] = []
    private var setting = false

    private init(_ title: String) {
        self.title = title
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: NSMenu.didAddItemNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(changed(_:)), name: NSMenu.didChangeItemNotification, object: nil)
    }

    func enable(_ on: Bool) {
        enabled = on
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.setHeld()
            if let item = Self.find(self.title, in: NSApp.mainMenu) { self.apply(to: item) }
        }
    }

    @objc private func changed(_ note: Notification) {
        guard let menu = note.object as? NSMenu, sequence(first: menu, next: { $0.supermenu }).contains(where: { $0 === NSApp.mainMenu }),
              let index = note.userInfo?["NSMenuItemIndex"] as? Int, (0..<menu.numberOfItems).contains(index), let item = menu.item(at: index) else { return }
        guard let hit = item.title == title && item.submenu != nil ? item : Self.find(title, in: item.submenu) else { return }
        apply(to: hit)
    }

    private func apply(to item: NSMenuItem) {
        set(item)
        holds.removeAll { $0.item == nil }
        guard !holds.contains(where: { $0.item === item }) else { return }
        let watch = item.observe(\.isEnabled) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.setHeld() }
        }
        holds.append(Hold(item: item, watch: watch))
    }

    private func setHeld() {
        for item in holds.compactMap(\.item) { set(item) }
    }

    private func set(_ item: NSMenuItem) {
        guard !setting, item.title == title, item.submenu != nil, item.isEnabled != enabled else { return }
        setting = true
        item.isEnabled = enabled
        setting = false
    }

    private static func find(_ title: String, in menu: NSMenu?) -> NSMenuItem? {
        for item in menu?.items ?? [] {
            if item.title == title, item.submenu != nil { return item }
            if let hit = find(title, in: item.submenu) { return hit }
        }
        return nil
    }
}
