import AppKit
import Foundation
import MacLensInterface
import SwiftUI

struct FileCommands: Commands {
    let recents: RecentsModel
    @FocusedObject private var menu: FileMenu?
    @FocusedObject private var gallery: GalleryModel?
    @AppStorage(FileActionsOptions.keepsRecentFiles.key) private var keepsRecentFiles = FileActionsOptions.keepsRecentFiles.fallback

    private var actions: FileActionsModel? { menu?.actions }

    private var pinTitle: Text {
        if let file = actions?.document(in: gallery), recents.list.isPinned(file) { return Text("Unpin from Open Recent", tableName: "FileActions") }
        return Text("Pin in Open Recent", tableName: "FileActions")
    }

    var body: some Commands {
        let _ = SubmenuParent.openWith.enable(actions?.fileOnDisk(in: gallery) != nil)
        CommandGroup(after: .newItem) {
            OpenRecentMenu(actions: actions, recents: recents, keeps: keepsRecentFiles)
            Button { actions?.togglePin(actions?.document(in: gallery)) } label: { pinTitle }
                .disabled(actions?.fileOnDisk(in: gallery) == nil)
            Divider()
            OpenWithMenu(actions: actions, tile: gallery?.sheetFile)
            Button {
                if let actions, let file = actions.fileOnDisk(in: gallery) { actions.showInFinder(file) }
            } label: {
                Text("Show in Finder", tableName: "FileActions")
            }
            .shortcut(.showInFinder)
            .disabled(actions?.fileOnDisk(in: gallery) == nil)
            Button { actions?.reload() } label: { Text("Reload", tableName: "FileActions") }
                .disabled(actions?.shown == nil)
            Divider()
            Button {
                if let actions, let file = actions.fileOnDisk(in: gallery) { Task { await actions.duplicate(file) } }
            } label: {
                Text("Duplicate", tableName: "FileActions")
            }
            .shortcut(.duplicate)
            .disabled(actions?.changesFile != true)
            Button {
                if let actions, let file = actions.fileOnDisk(in: gallery) { Task { await actions.rename(file) } }
            } label: {
                Text("Rename…", tableName: "FileActions")
            }
            .shortcut(.rename)
            .disabled(actions?.changesFile != true)
            Button {
                if let actions, let file = actions.fileOnDisk(in: gallery) { Task { await actions.moveTo(file) } }
            } label: {
                Text("Move To…", tableName: "FileActions")
            }
            .disabled(actions?.changesFile != true)
            Divider()
            if let actions {
                ShareFileItem(actions: actions, tile: gallery?.sheetFile)
            } else {
                ShareMenuItem(file: nil)
            }
            Button { actions?.stopDownload() } label: { Text("Stop Downloading", tableName: "FileActions") }
                .shortcut(.stopDownload)
                .disabled(actions?.isDownloading != true)
        }
        ImportFromDevicesCommands()
        CommandGroup(replacing: .pasteboard) {
            Button { FileActionsModel.cut(in: actions) } label: { Text("Cut", tableName: "FileActions") }
                .shortcut(.cut)
            Button { FileActionsModel.copy(in: actions, tile: gallery?.sheetFile) } label: { Text("Copy", tableName: "FileActions") }
                .shortcut(.copy)
            Button { FileActionsModel.paste(in: actions) } label: { Text("Paste", tableName: "FileActions") }
                .shortcut(.paste)
            Button { FileActionsModel.delete(in: actions) } label: { Text("Delete", tableName: "FileActions") }
            Button { FileActionsModel.selectAll(in: actions) } label: { Text("Select All", tableName: "FileActions") }
                .shortcut(.selectAll)
            Divider()
            Button {
                if let actions, let file = actions.shownFile(in: gallery) { actions.copyImage(file) }
            } label: {
                Text("Copy Image", tableName: "FileActions")
            }
            .shortcut(.copyImage)
            .disabled(actions?.canCopyImage(in: gallery) != true)
            Button {
                actions?.copyPathname(actions?.document(in: gallery))
            } label: {
                Text("Copy as Pathname", tableName: "FileActions")
            }
            .shortcut(.copyPathname)
            .disabled(actions?.document(in: gallery) == nil)
            Button {
                if let actions, let file = actions.shownFile(in: gallery) { actions.copyBase64(file) }
            } label: {
                Text("Copy as Base64", tableName: "FileActions")
            }
            .disabled(actions?.canCopyBase64(of: actions?.shownFile(in: gallery)) != true)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button { actions?.moveToTrash(gallery?.sheetFile) } label: { Text("Move to Trash", tableName: "FileActions") }
                .shortcut(.moveToTrash)
                .disabled(actions?.changesFile != true)
            Button { actions?.deleteImmediately(gallery?.sheetFile) } label: { Text("Delete Immediately…", tableName: "FileActions") }
                .shortcut(.deleteImmediately)
                .disabled(actions?.changesFile != true)
        }
    }

    struct OpenRecentMenu: View {
        let actions: FileActionsModel?
        @ObservedObject var recents: RecentsModel
        let keeps: Bool

        var body: some View {
            let list = keeps ? recents.list : RecentFiles(entries: recents.list.pinned)
            let live = actions != nil && !list.isEmpty
            let _ = SubmenuParent.openRecent.enable(live)
            Menu {
                ForEach(list.pinned, id: \.url) { entry in
                    Button {
                        actions?.openRecent(entry.url)
                    } label: {
                        Label { Text(verbatim: entry.url.lastPathComponent) } icon: { Image(systemName: "pin.fill") }
                    }
                }
                if !list.pinned.isEmpty, !list.recents.isEmpty { Divider() }
                ForEach(list.recents, id: \.url) { entry in
                    Button { actions?.openRecent(entry.url) } label: { Text(verbatim: entry.url.lastPathComponent) }
                }
                if !list.isEmpty { Divider() }
                Button { recents.clear() } label: { Text("Clear Menu", tableName: "FileActions") }
                    .disabled(list.recents.isEmpty)
            } label: {
                Text("Open Recent", tableName: "FileActions")
            }
            .disabled(!live)
        }
    }

    struct OpenWithMenu: View {
        let actions: FileActionsModel?
        let tile: URL?

        var body: some View {
            Menu {
                if let actions {
                    Rows(actions: actions, tile: tile)
                } else {
                    Button {} label: { Text("Other…", tableName: "FileActions") }
                        .disabled(true)
                }
            } label: {
                Text("Open With", tableName: "FileActions")
            }
        }

        struct Rows: View {
            @ObservedObject var actions: FileActionsModel
            let tile: URL?

            var body: some View {
                let file = tile ?? actions.fileOnDisk
                let apps = file == nil ? [] : actions.openWithApps(tile: tile)
                Group {
                    ForEach(apps) { app in
                        Button {
                            if let file { actions.open(file, with: app.url) }
                        } label: {
                            Label { Text(app.title) } icon: { Image(nsImage: OpenWithIcons.shared.image(for: app)) }
                        }
                    }
                    if !apps.isEmpty { Divider() }
                    Button { if let file { actions.openWithOther(file) } } label: { Text("Other…", tableName: "FileActions") }
                }
                .disabled(file.map { actions.viewer.isWaiting($0) } ?? true)
            }
        }
    }

    struct ShareFileItem: View {
        @ObservedObject var actions: FileActionsModel
        let tile: URL?

        var body: some View {
            ShareMenuItem(file: actions.shownFile(tile: tile))
        }
    }
}

extension GalleryModel {
    var sheetFile: URL? { showsContactSheet && files.indices.contains(selection) ? files[selection] : nil }
}

extension FileActionsModel {
    func fileOnDisk(in gallery: GalleryModel?) -> URL? { gallery?.sheetFile ?? fileOnDisk }

    func document(in gallery: GalleryModel?) -> URL? { viewer.inArchive ? viewer.documentURL : gallery?.sheetFile ?? viewer.documentURL }

    func shownFile(in gallery: GalleryModel?) -> URL? { shownFile(tile: gallery?.sheetFile) }

    func shownFile(tile: URL?) -> URL? {
        guard let tile else { return shown }
        return viewer.isWaiting(tile) ? nil : tile
    }

    func canCopyImage(in gallery: GalleryModel?) -> Bool {
        guard gallery?.sheetFile != nil else { return hasPicture }
        return shownFile(in: gallery).map { !viewer.lister.isVideo($0) } ?? false
    }

    func openWithApps(in gallery: GalleryModel?) -> [OpenWith.App] { openWithApps(tile: gallery?.sheetFile) }

    func openWithApps(tile: URL?) -> [OpenWith.App] { tile == nil ? apps : tileApps }
}
