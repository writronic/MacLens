import AppKit
import Combine
import Foundation
import SwiftUI

struct SettingsEntry: Equatable {
    let item: SettingsItem
    let pane: SettingsPane
    let title: String
    let keywords: [String]
}

enum SettingsItem: String, CaseIterable, Identifiable {
    case reopensLastFile, keepsRecentFiles
    case confirmsTrash, confirmsDeleteImmediately, deletesWithDeleteKey, afterDelete, showsBatchProgressInDock, showsPrintPanel, appearance, language, softwareUpdate, settingsFile, resetSettings
    case enlargesSmallPictures, zoomOutPastFit, resetsZoom, zoomSpeed, zoomStep, animatesZoom, zoomPercentage, navigator, sharpPixels, fitMode, background, fillsPictureOnly, checkerboardOnlyBehindTransparency, autoplayMotionPhotos
    case videoEngine
    case showsWholeFolder, includesSubfolders, sortsArchivePagesByFolder, stepSpeed, quickPreviews, scrollWheel, clickSides
    case preloadCount, cacheMemory, biggestFile, biggestSize
    case doubleClick, scrolling
    case showToolbar, showStatusBar, showInterface, edgeArrows, hoverBar, escLeavesFullScreen, showsOpenLastFileButton, showsPasteButton, showsSetDesktopPicture
    case fitsWindow, windowMargin, keepsWindowCentered, floatsOnTop, showsFullPath
    case galleryPosition, thumbnailSize, thumbnailSpacing, thumbnailShape, contactSheetSize, contactSheetSpacing, contactSheetShape, galleryHeader, motionBadges, galleryWheel
    case slideshowDuration
    case keyboardShortcuts
    case commonImages, cameraRAW, otherImages, archives

    var id: Self { self }

    var entry: SettingsEntry {
        switch self {
        case .reopensLastFile: row(.general, String(localized: "Open the last image at launch", table: "Settings"), [String(localized: "Startup", table: "Settings")])
        case .keepsRecentFiles: row(.general, String(localized: "Keep a list of recent files", table: "Settings"), [String(localized: "Recent Items", table: "Settings")])
        case .confirmsTrash: row(.general, String(localized: "Ask before moving to the Trash", table: "Settings"))
        case .confirmsDeleteImmediately: row(.general, String(localized: "Ask before deleting immediately", table: "Settings"))
        case .deletesWithDeleteKey: row(.general, String(localized: "Delete key moves the image to the Trash", table: "Settings"))
        case .afterDelete:
            row(.general, String(localized: "After deleting, show", table: "Settings"), [
                String(localized: "Previous Item", table: "ViewTools"), String(localized: "Next Item", table: "ViewTools"),
            ])
        case .showsBatchProgressInDock: row(.general, String(localized: "Show Batch Progress in the Dock", table: "Settings"))
        case .showsPrintPanel: row(.general, String(localized: "Show Print Panel", table: "Settings"), [String(localized: "Preview", table: "Settings")])
        case .appearance:
            row(.general, String(localized: "Appearance", table: "Settings"), [
                String(localized: "System", table: "Settings"), String(localized: "Light", table: "Settings"), String(localized: "Dark", table: "Settings"),
            ])
        case .language: row(.general, String(localized: "Language", table: "Settings"))
        case .softwareUpdate:
            row(.general, String(localized: "Automatically check for updates", table: "Settings"), [String(localized: "Software Update", table: "Settings")])
        case .settingsFile:
            row(.general, String(localized: "Import Settings", table: "Settings"), [
                String(localized: "Export Settings", table: "Settings"), String(localized: "Settings File", table: "Settings"),
            ])
        case .resetSettings: row(.general, String(localized: "Reset Settings", table: "Settings"))
        case .enlargesSmallPictures: row(.viewer, String(localized: "Zoom to fit enlarges small images", table: "Settings"))
        case .zoomOutPastFit: row(.viewer, String(localized: "Allow zooming out past the window size", table: "Settings"))
        case .resetsZoom: row(.viewer, String(localized: "Reset zoom when the image changes", table: "Settings"))
        case .zoomSpeed: row(.viewer, String(localized: "Zoom speed", table: "Settings"))
        case .zoomStep: row(.viewer, String(localized: "Zoom step", table: "Settings"))
        case .animatesZoom: row(.viewer, String(localized: "Animate zooming", table: "Settings"))
        case .zoomPercentage: row(.viewer, String(localized: "Show the zoom percentage", table: "Settings"))
        case .navigator: row(.viewer, String(localized: "Show the navigator when zoomed in", table: "Settings"))
        case .sharpPixels: row(.viewer, String(localized: "Show pixels sharply when zoomed in", table: "Settings"))
        case .fitMode: row(.viewer, String(localized: "Fit", table: "Settings"), FitMode.allCases.map(\.title))
        case .background: row(.viewer, String(localized: "Background", table: "ViewTools"), PictureBackground.allCases.map(\.title))
        case .fillsPictureOnly: row(.viewer, String(localized: "Fill only the image’s area", table: "Settings"))
        case .checkerboardOnlyBehindTransparency: row(.viewer, String(localized: "Show Checkerboard Only Behind Transparent Pictures", table: "Settings"))
        case .autoplayMotionPhotos:
            row(.viewer, String(localized: "Autoplay Live Photos and motion photos", table: "Settings"), [String(localized: "Live Photos", table: "Settings")])
        case .videoEngine:
            row(.video, String(localized: "Video Engine", table: "VideoEngine"), [
                String(localized: "Apple’s engine", table: "VideoEngine"), String(localized: "MacLens’s engine", table: "VideoEngine"),
            ])
        case .showsWholeFolder: row(.navigation, String(localized: "Show all images in the folder", table: "Settings"))
        case .includesSubfolders: row(.navigation, String(localized: "Include subfolders", table: "Settings"))
        case .sortsArchivePagesByFolder: row(.navigation, String(localized: "Sort archive pages by folder", table: "Settings"))
        case .stepSpeed: row(.navigation, String(localized: "Step speed when a key is held", table: "Settings"))
        case .quickPreviews: row(.navigation, String(localized: "Show quick previews while a key is held", table: "Settings"))
        case .scrollWheel:
            row(.navigation, String(localized: "Scroll wheel", table: "Settings"), [
                String(localized: "Next and Previous Image", table: "Settings"), String(localized: "Zoom", table: "Settings"), String(localized: "Scroll", table: "Settings"),
            ])
        case .clickSides: row(.navigation, String(localized: "Click the left or right side to change images", table: "Settings"))
        case .preloadCount: row(.navigation, String(localized: "Images kept ready", table: "Settings"), [String(localized: "Preloading", table: "Settings")])
        case .cacheMemory:
            row(.navigation, String(localized: "Memory", table: "Settings"), [String(localized: "Preloading", table: "Settings"), String(localized: "Automatic", table: "Settings")])
        case .biggestFile:
            row(.navigation, String(localized: "Biggest file", table: "Settings"), [String(localized: "Preloading", table: "Settings"), String(localized: "No Limit", table: "Settings")])
        case .biggestSize:
            row(.navigation, String(localized: "Biggest size in pixels", table: "Settings"), [String(localized: "Preloading", table: "Settings"), String(localized: "No Limit", table: "Settings")])
        case .doubleClick:
            row(.mouseTrackpad, String(localized: "Double-click", table: "Settings"), [
                String(localized: "Zoom to Fit", table: "Zoom"), String(localized: "Switch Between Fit and Actual Size", table: "Settings"),
                String(localized: "Enter Full Screen", table: "Settings"), String(localized: "Do Nothing", table: "Settings"),
            ])
        case .scrolling:
            row(.mouseTrackpad, String(localized: "Scrolling", table: "Settings"), [
                String(localized: "Automatic", table: "Settings"), String(localized: "Trackpad", table: "Settings"), String(localized: "Mouse Wheel", table: "Settings"),
            ])
        case .showToolbar: row(.interface, String(localized: "Show Toolbar", table: "Settings"))
        case .showStatusBar: row(.interface, String(localized: "Show Status Bar", table: "Settings"))
        case .showInterface: row(.interface, String(localized: "Show the interface", table: "Settings"))
        case .edgeArrows: row(.interface, String(localized: "Show arrows at the edges", table: "Settings"))
        case .hoverBar: row(.interface, String(localized: "Show the hover bar", table: "Settings"))
        case .escLeavesFullScreen: row(.interface, String(localized: "Esc leaves full screen", table: "Settings"))
        case .showsOpenLastFileButton: row(.interface, String(localized: "Show Open Last File in the Empty Window", table: "Windows"))
        case .showsPasteButton: row(.interface, String(localized: "Show Paste in the Empty Window", table: "Windows"))
        case .showsSetDesktopPicture:
            row(.interface, String(localized: "Show Set Desktop Picture in the Tools Menu", table: "Settings"), [String(localized: "Wallpaper", table: "Settings")])
        case .fitsWindow: row(.window, String(localized: "Fit the window to each image", table: "Settings"))
        case .windowMargin: row(.window, String(localized: "Screen margin", table: "Settings"), [String(localized: "Window", table: "Settings")])
        case .keepsWindowCentered: row(.window, String(localized: "Keep the window centered", table: "Settings"))
        case .floatsOnTop: row(.window, String(localized: "Float on Top", table: "Settings"), [String(localized: "Window", table: "Settings")])
        case .showsFullPath: row(.window, String(localized: "Show the full path in the title", table: "Settings"), [String(localized: "Window", table: "Settings")])
        case .galleryPosition:
            row(.gallery, String(localized: "Position", table: "Gallery"), [
                String(localized: "Top", table: "Gallery"), String(localized: "Bottom", table: "Gallery"),
                String(localized: "Left", table: "Gallery"),
            ])
        case .thumbnailSize: row(.gallery, String(localized: "Thumbnail Size", table: "Gallery"))
        case .thumbnailSpacing: row(.gallery, String(localized: "Spacing", table: "Settings"))
        case .thumbnailShape: row(.gallery, String(localized: "Shape", table: "Gallery"), Self.shapes)
        case .contactSheetSize: row(.gallery, Self.contactSheet(String(localized: "Thumbnail Size", table: "Gallery")))
        case .contactSheetSpacing: row(.gallery, Self.contactSheet(String(localized: "Spacing", table: "Settings")))
        case .contactSheetShape: row(.gallery, Self.contactSheet(String(localized: "Shape", table: "Gallery")), Self.shapes)
        case .galleryHeader: row(.gallery, Self.contactSheet(String(localized: "Show the header", table: "Settings")))
        case .motionBadges: row(.gallery, String(localized: "Show motion photo badges", table: "Settings"))
        case .galleryWheel:
            row(.gallery, String(localized: "Scroll wheel in the gallery", table: "Settings"), [
                String(localized: "Scrolls the Gallery", table: "Settings"), String(localized: "Changes Images", table: "Settings"),
            ])
        case .slideshowDuration: row(.slideshow, String(localized: "Duration", table: "Settings"), [String(localized: "Slideshow", table: "Settings")])
        case .keyboardShortcuts: row(.keyboardShortcuts, String(localized: "Keyboard Shortcuts", table: "Settings"), [String(localized: "Restore Defaults", table: "Settings")])
        case .commonImages: row(.defaultViewer, String(localized: "Common Images", table: "Settings"), Self.defaultApp)
        case .cameraRAW: row(.defaultViewer, String(localized: "Camera RAW", table: "Settings"), Self.defaultApp)
        case .otherImages: row(.defaultViewer, String(localized: "Other Images", table: "Settings"), Self.defaultApp)
        case .archives: row(.defaultViewer, String(localized: "Archives", table: "Settings"), Self.defaultApp)
        }
    }

    private func row(_ pane: SettingsPane, _ title: String, _ keywords: [String] = []) -> SettingsEntry {
        SettingsEntry(item: self, pane: pane, title: title, keywords: keywords)
    }

    private static var shapes: [String] {
        [
            String(localized: "Fit", table: "Gallery"), String(localized: "Fill", table: "Gallery"),
            String(localized: "Square", table: "Gallery"), String(localized: "Square Fill", table: "Gallery"),
        ]
    }

    private static var defaultApp: [String] {
        [String(localized: "Open with MacLens", table: "Settings"), String(localized: "Default App", table: "Settings")]
    }

    private static func contactSheet(_ row: String) -> String {
        String(format: String(localized: "%@: %@", table: "Settings"), String(localized: "Contact Sheet", table: "Settings"), row)
    }
}

enum SettingsSearch {
    struct Group: Identifiable {
        let pane: SettingsPane
        let entries: [SettingsEntry]

        var id: SettingsPane { pane }
    }

    static let entries = SettingsItem.allCases.map(\.entry)

    static func trimmed(_ query: String) -> String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func matches(_ query: String, in entry: SettingsEntry) -> Bool {
        let needle = trimmed(query)
        guard !needle.isEmpty else { return false }
        return entry.title.localizedStandardContains(needle) || entry.keywords.contains { $0.localizedStandardContains(needle) }
    }

    static func results(for query: String, in entries: [SettingsEntry] = SettingsSearch.entries) -> [Group] {
        let found = entries.filter { matches(query, in: $0) }
        return SettingsPane.allCases.compactMap { pane in
            let inPane = found.filter { $0.pane == pane }
            return inPane.isEmpty ? nil : Group(pane: pane, entries: inPane)
        }
    }

    static func scrollOffset(rowMidY: CGFloat, visibleHeight: CGFloat, documentHeight: CGFloat, scale: CGFloat) -> CGFloat {
        let wanted = rowMidY - visibleHeight / 6
        let clamped = min(max(wanted, 0), max(0, documentHeight - visibleHeight))
        return (clamped * scale).rounded() / scale
    }
}

struct SettingsFlash: Equatable {
    let item: SettingsItem
    let serial: Int
}

@MainActor final class SettingsSearchModel: ObservableObject {
    enum Escape: Equatable {
        case clear, close
    }

    @Published var query = "" {
        didSet { selection = nil }
    }
    @Published private(set) var selection: SettingsItem?
    @Published private(set) var flash: SettingsFlash?
    private(set) var holding: Task<Void, Never>?
    weak var field: NSSearchField?
    private let settings: SettingsSelection
    private let hold: Duration
    private let reduceMotion: () -> Bool
    private var serial = 0
    private var pending: SettingsItem?
    private var anchors: [SettingsItem: WeakAnchor] = [:]

    private struct WeakAnchor {
        weak var view: NSView?
    }

    init(
        settings: SettingsSelection,
        hold: Duration = SettingsWindow.Metrics.flashHold,
        reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    ) {
        self.settings = settings
        self.hold = hold
        self.reduceMotion = reduceMotion
    }

    var groups: [SettingsSearch.Group] { SettingsSearch.results(for: query) }

    var isSearching: Bool { !SettingsSearch.trimmed(query).isEmpty }

    var showsNoResults: Bool { isSearching && groups.isEmpty }

    private var shown: [SettingsItem] { groups.flatMap { $0.entries.map(\.item) } }

    func moveDown() {
        let items = shown
        guard !items.isEmpty else { return }
        let next = selection.flatMap(items.firstIndex(of:)).map { min($0 + 1, items.count - 1) } ?? 0
        selection = items[next]
    }

    func moveUp() {
        guard let current = selection, let index = shown.firstIndex(of: current) else { return }
        selection = index == 0 ? nil : shown[index - 1]
    }

    func openSelection() {
        if let selection { open(selection) }
    }

    func escape() -> Escape {
        guard !query.isEmpty else { return .close }
        clear()
        return .clear
    }

    func clear() { query = "" }

    func open(_ item: SettingsItem) {
        selection = item
        settings.visit(item.entry.pane)
        serial += 1
        let mine = SettingsFlash(item: item, serial: serial)
        flash = mine
        pending = item
        reveal()
        holding?.cancel()
        holding = Task { [hold] in
            try? await Task.sleep(for: hold)
            guard flash == mine else { return }
            withAnimation(reduceMotion() ? nil : .easeOut(duration: SettingsWindow.Metrics.flashFade)) { flash = nil }
        }
    }

    func register(_ item: SettingsItem, _ view: NSView) {
        anchors[item] = WeakAnchor(view: view)
        if pending == item { reveal() }
    }

    private func reveal() {
        guard let item = pending, let view = anchors[item]?.view, view.window != nil else { return }
        pending = nil
        Task {
            await Task.yield()
            Self.scroll(to: view)
        }
    }

    private static func scroll(to view: NSView) {
        guard let scroll = view.enclosingScrollView, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let rect = document.convert(view.bounds, from: view)
        let height = document.bounds.height
        let fromTop = document.isFlipped ? rect.midY : height - rect.midY
        let offset = SettingsSearch.scrollOffset(
            rowMidY: fromTop, visibleHeight: clip.bounds.height, documentHeight: height, scale: scroll.window?.backingScaleFactor ?? 1
        )
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: document.isFlipped ? offset : height - clip.bounds.height - offset))
        scroll.reflectScrolledClipView(clip)
    }
}

nonisolated enum SettingsSearchKey: EnvironmentKey {
    static var defaultValue: SettingsSearchModel? { nil }
}

extension EnvironmentValues {
    var settingsSearch: SettingsSearchModel? {
        get { self[SettingsSearchKey.self] }
        set { self[SettingsSearchKey.self] = newValue }
    }
}

extension View {
    func settingsAnchor(_ item: SettingsItem?) -> some View { modifier(SettingsAnchor(item: item)) }
}

private struct SettingsAnchor: ViewModifier {
    let item: SettingsItem?
    @Environment(\.settingsSearch) private var model

    func body(content: Content) -> some View {
        if let model, let item {
            content
                .background(SettingsAnchorView(item: item, model: model))
                .overlay { SettingsFlashOverlay(item: item, model: model) }
        } else {
            content
        }
    }
}

private struct SettingsAnchorView: NSViewRepresentable {
    let item: SettingsItem
    let model: SettingsSearchModel

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.item = item
        view.model = model
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {}

    final class Anchor: NSView {
        var item: SettingsItem?
        weak var model: SettingsSearchModel?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, let item { model?.register(item, self) }
        }
    }
}

private struct SettingsFlashOverlay: View {
    let item: SettingsItem
    @ObservedObject var model: SettingsSearchModel
    @Environment(\.colorScheme) private var scheme
    private let radius: CGFloat = 6
    private let outset = EdgeInsets(top: -4, leading: -7, bottom: -4, trailing: -7)

    var body: some View {
        if model.flash?.item == item {
            let blue = Color(nsColor: .systemBlue)
            RoundedRectangle(cornerRadius: radius)
                .fill(blue.opacity(scheme == .dark ? SettingsWindow.Metrics.flashWashDark : SettingsWindow.Metrics.flashWashLight))
                .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(blue, lineWidth: SettingsWindow.Metrics.flashStroke) }
                .padding(outset)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
        }
    }
}
