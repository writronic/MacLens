import AppKit
import Foundation
import MacLensInterface

struct GalleryDesktop {
    var picture = DesktopPicture()
    var editor: (any PictureEditing)?
    let defaults: UserDefaults
    weak var window: NSWindow?
}

enum GalleryMenu {
    static func background(_ defaults: UserDefaults, viewer: ViewerModel) -> NSMenu {
        let menu = NSMenu()
        let edges: [(String, GalleryOptions.Edge)] = [
            (String(localized: "Bottom", table: "Gallery"), .bottom),
            (String(localized: "Top", table: "Gallery"), .top),
            (String(localized: "Left", table: "Gallery"), .left),
        ]
        menu.addItem(choices(String(localized: "Position", table: "Gallery"), edges, GalleryOptions.galleryEdge, defaults))
        menu.addItem(choices(String(localized: "Shape", table: "Gallery"), shapes, GalleryOptions.stripShape, defaults))
        menu.addItem(.separator())
        if GalleryOptions.galleryEdge.read(defaults) != .left {
            let size = String(localized: "Thumbnail Size", table: "Gallery")
            let heading = NSMenuItem(title: size, action: nil, keyEquivalent: "")
            heading.isEnabled = false
            menu.addItem(heading)
            menu.addItem(sizeItem(size, defaults))
            menu.addItem(.separator())
        }
        let hide = GalleryOptions.galleryEdge.read(defaults) == .left
            ? String(localized: "Hide Sidebar", table: "Gallery") : String(localized: "Hide Thumbnails", table: "Gallery")
        menu.addItem(GalleryMenuAction.item(hide) {
            viewer.windows.showsStrip = false
            defaults.set(false, forKey: GalleryOptions.showsThumbnails.key)
        })
        return menu
    }

    static func item(for file: URL, actions: FileActionsModel?, desktop: GalleryDesktop? = nil) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let present = actions?.viewer.isWaiting(file) != true
        let editable = actions?.viewer.inArchive != true
        menu.addItem(openWith(file, actions, present: present))
        menu.addItem(action(String(localized: "Show in Finder", table: "FileActions"), actions) { $0.showInFinder(file) })
        menu.addItem(.separator())
        menu.addItem(action(String(localized: "Copy", table: "FileActions"), actions, enabled: present) { $0.copy(file) })
        menu.addItem(action(String(localized: "Copy as Base64", table: "FileActions"), actions, enabled: present) { $0.copyBase64(file) })
        menu.addItem(action(String(localized: "Duplicate", table: "FileActions"), actions, enabled: editable) { model in Task { await model.duplicate(file) } })
        menu.addItem(.separator())
        if let desktop, DesktopPictureOptions.showsMenuItems.read(desktop.defaults) {
            menu.addItem(action(String(localized: "Set Desktop Picture", table: "DesktopPicture"), actions, enabled: canSetDesktop(file, actions, desktop)) {
                setDesktop(file, $0, desktop)
            })
            menu.addItem(.separator())
        }
        menu.addItem(action(String(localized: "Move to Trash", table: "FileActions"), actions, enabled: editable) { $0.moveToTrash(file) })
        return menu
    }

    private static func canSetDesktop(_ file: URL, _ actions: FileActionsModel?, _ desktop: GalleryDesktop) -> Bool {
        guard let actions, desktop.editor != nil, !actions.viewer.isWaiting(file), !actions.viewer.lister.isVideo(file) else { return false }
        return !actions.isShown(file) || actions.viewer.hasPicture
    }

    private static func setDesktop(_ file: URL, _ actions: FileActionsModel, _ desktop: GalleryDesktop) {
        guard let editor = desktop.editor else { return }
        let viewer = actions.viewer
        let shown = actions.isShown(file)
        let turned: PictureEdit = {
            var edit = PictureEdit()
            if shown {
                edit.quarterTurns = viewer.orientation.turns
                edit.flipped = viewer.orientation.flipped
            }
            return edit
        }()
        let page = shown ? viewer.page : 0
        let screens = [desktop.window?.screen ?? NSScreen.main].compactMap { $0 }
        let style = DesktopPictureOptions.option.read(desktop.defaults)
        let temporary = viewer.inArchive || viewer.isUntitled
        let (picture, loader, render) = (desktop.picture, actions.loader, viewer.editedRender(of: file))
        viewer.settingDesktop?.cancel()
        viewer.settingDesktop = Task {
            do {
                if let render {
                    let kept = try await picture.write(try await render(), edit: PictureEdit(), named: DesktopPicture.name(of: file), editor: editor)
                    await picture.set(kept, edit: PictureEdit(), style: style, on: screens, editor: editor, loader: loader)
                } else {
                    await picture.set(file, edit: turned, style: style, on: screens, editor: editor, loader: loader, temporary: temporary, page: page)
                }
            } catch {
                if !Task.isCancelled { picture.report(error) }
            }
        }
    }

    private static func action(_ title: String, _ actions: FileActionsModel?, enabled: Bool = true, run: @escaping (FileActionsModel) -> Void) -> NSMenuItem {
        let item = GalleryMenuAction.item(title) { if let actions { run(actions) } }
        item.isEnabled = actions != nil && enabled
        return item
    }

    private static func openWith(_ file: URL, _ actions: FileActionsModel?, present: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Open With", table: "FileActions"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        item.submenu = submenu
        item.isEnabled = actions != nil && present
        guard let actions, present else { return item }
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

    static func grid(_ defaults: UserDefaults) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(choices(String(localized: "Shape", table: "Gallery"), shapes, GalleryOptions.galleryShape, defaults))
        return menu
    }

    private static var shapes: [(String, GalleryOptions.Shape)] {
        [
            (String(localized: "Fit", table: "Gallery"), .fit),
            (String(localized: "Fill", table: "Gallery"), .fill),
            (String(localized: "Square", table: "Gallery"), .square),
            (String(localized: "Square Fill", table: "Gallery"), .squareFill),
        ]
    }

    private static func choices<Value: RawRepresentable & Equatable>(
        _ title: String, _ values: [(String, Value)], _ option: Option<Value>, _ defaults: UserDefaults
    ) -> NSMenuItem where Value.RawValue == String {
        let current = option.read(defaults)
        let submenu = NSMenu(title: title)
        for (name, value) in values {
            let item = GalleryMenuAction.item(name) { defaults.set(value.rawValue, forKey: option.key) }
            item.state = value == current ? .on : .off
            submenu.addItem(item)
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    private static func sizeItem(_ title: String, _ defaults: UserDefaults) -> NSMenuItem {
        let option = GalleryOptions.stripItemSize
        let slider = GallerySizeSlider(value: option.read(defaults).rounded()) { defaults.set($0, forKey: option.key) }
        slider.setAccessibilityLabel(title)
        let holder = NSView(frame: CGRect(x: 0, y: 0, width: 220, height: 28))
        slider.frame = CGRect(x: 20, y: 4, width: 180, height: 20)
        holder.addSubview(slider)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.view = holder
        return item
    }
}

final class GalleryMenuAction: NSObject {
    private let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
    }

    static func item(_ title: String, run: @escaping () -> Void) -> NSMenuItem {
        let action = GalleryMenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(GalleryMenuAction.chosen(_:)), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }

    @objc func chosen(_ sender: Any?) {
        run()
    }
}

final class GallerySizeSlider: NSSlider {
    private var moved: (Double) -> Void = { _ in }

    convenience init(value: Double, moved: @escaping (Double) -> Void) {
        self.init(value: value, minValue: 40, maxValue: 150, target: nil, action: nil)
        self.moved = moved
        target = self
        action = #selector(slid)
        isContinuous = true
    }

    @objc private func slid() {
        let value = doubleValue.rounded()
        doubleValue = value
        moved(value)
    }
}
