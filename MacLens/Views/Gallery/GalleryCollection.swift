import AppKit
import Combine
import CoreGraphics
import Foundation
import MacLensInterface

final class GalleryStripView: NSCollectionView {
    var clicked: (IndexPath, Int) -> Void = { _, _ in }
    var activated: () -> Void = {}
    var contextMenu: (IndexPath?) -> NSMenu? = { _ in nil }
    var dragged: (IndexPath, NSEvent) -> Void = { _, _ in }
    var grid = false
    private var pressed: (path: IndexPath, event: NSEvent)?

    override var acceptsFirstResponder: Bool { grid }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        if grid { window?.makeFirstResponder(self) }
        pressed = indexPathForItem(at: convert(event.locationInWindow, from: nil)).map { ($0, event) }
        if grid, let path = pressed?.path { clicked(path, event.clickCount) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed else { return }
        let (x, y) = (event.locationInWindow.x - start.event.locationInWindow.x, event.locationInWindow.y - start.event.locationInWindow.y)
        guard hypot(x, y) > GalleryDrag.threshold else { return }
        pressed = nil
        dragged(start.path, start.event)
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        if !grid, let path = pressed?.path { clicked(path, event.clickCount) }
    }

    override func keyDown(with event: NSEvent) {
        guard grid else { return super.keyDown(with: event) }
        let page = visibleRect.height
        switch event.keyCode {
        case 36, 76: activated()
        case 115: scroll(to: 0)
        case 119: scroll(to: bounds.height)
        case 116: scroll(to: visibleRect.minY - page)
        case 121: scroll(to: visibleRect.minY + page)
        case 124 where selectionIndexPaths.first.map({ $0.item == numberOfItems(inSection: $0.section) - 1 }) == true: break
        default: super.keyDown(with: event)
        }
    }

    private func scroll(to y: CGFloat) {
        scroll(NSPoint(x: visibleRect.minX, y: min(max(y, 0), max(bounds.height - visibleRect.height, 0))))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenu(indexPathForItem(at: convert(event.locationInWindow, from: nil)))
    }
}

final class GalleryCollection: NSScrollView, NSCollectionViewDelegateFlowLayout, NSCollectionViewPrefetching, NSMenuDelegate {
    struct Options: Equatable {
        var edge = GalleryOptions.Edge.bottom
        var shape = GalleryOptions.stripShape.fallback
        var side = GalleryOptions.stripItemSize.fallback
        var spacing = GalleryOptions.stripSpacing.fallback

        var horizontal: Bool { edge == .bottom || edge == .top }
    }

    static let inset: CGFloat = 12
    static let gridInset: CGFloat = 20
    static let sidebarInset: CGFloat = 17
    static let sidebarSpacing: CGFloat = 4
    static let sidebarMinimum = CGFloat(GalleryOptions.sidebarWidths.lowerBound)

    let collection = GalleryStripView()
    let gallery: GalleryModel
    let viewer: ViewerModel
    let defaults: UserDefaults
    let isGrid: Bool
    var timeZone = TimeZone.current
    var locale = Locale.current
    var actions: FileActionsModel?
    var editor: (any PictureEditing)?
    var desktopPicture = DesktopPicture()
    var beginDrag: (NSDraggingItem, NSEvent) -> Void = { _, _ in }
    private let dragSource = GalleryDrag()
    private var wheel = GalleryWheel()
    private(set) var options: Options?
    private(set) var cellUpdates = 0
    private(set) var layoutInvalidations = 0
    private(set) var aspectReads = 0
    private var aspects: [CGFloat] = []
    private var paneWidth: CGFloat?
    private var pendingWidth: Double?
    private var paneInset: CGFloat = 0
    private let flow = GalleryFlow()
    private weak var earlier: NSResponder?
    private let labelColors = NSWorkspace.shared.fileLabelColors
    private var listed: [URL] = []
    private var shownIndex = 0
    private var shownPath: String?
    private(set) var menuPath: String?
    private weak var openMenu: NSMenu?
    private var scrollPending = false
    private var subscriptions: Set<AnyCancellable> = []
    private lazy var source = NSCollectionViewDiffableDataSource<Int, URL>(collectionView: collection) { [unowned self] view, path, url in
        let item = view.makeItem(withIdentifier: GalleryItem.identifier, for: path)
        if let item = item as? GalleryItem { configure(item.tile, url) }
        return item
    }

    init(gallery: GalleryModel, viewer: ViewerModel, defaults: UserDefaults, isGrid: Bool = false) {
        self.gallery = gallery
        self.viewer = viewer
        self.defaults = defaults
        self.isGrid = isGrid
        super.init(frame: .zero)
        drawsBackground = false
        borderType = .noBorder
        autohidesScrollers = true
        scrollerStyle = .overlay
        documentView = collection
        collection.collectionViewLayout = flow
        collection.backgroundColors = [.clear]
        collection.grid = isGrid
        collection.isSelectable = isGrid
        collection.allowsMultipleSelection = false
        collection.allowsEmptySelection = !isGrid
        collection.register(GalleryItem.self, forItemWithIdentifier: GalleryItem.identifier)
        collection.delegate = self
        collection.prefetchDataSource = self
        collection.dataSource = source
        collection.setAccessibilityLabel(isGrid ? String(localized: "Contact Sheet", table: "Settings") : String(localized: "Thumbnails", table: "Gallery"))
        collection.clicked = { [weak self] in self?.clicked($0, count: $1) }
        collection.activated = { [weak self] in self?.openSelection() }
        collection.contextMenu = { [weak self] in self?.menu(at: $0) }
        beginDrag = { [unowned self] in collection.beginDraggingSession(with: [$0], event: $1, source: dragSource) }
        collection.dragged = { [weak self] in self?.startDrag(from: $0, event: $1) }
        gallery.$files.sink { [weak self] in self?.list($0) }.store(in: &subscriptions)
        if isGrid {
            gallery.$selection.sink { [weak self] in self?.move(to: $0) }.store(in: &subscriptions)
        } else {
            viewer.$index.sink { [weak self] in self?.move(to: $0) }.store(in: &subscriptions)
        }
        gallery.changes.sink { [weak self] in self?.changed($0) }.store(in: &subscriptions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func apply(_ options: Options) {
        guard options != self.options else { return }
        let reshaped = options.shape != self.options?.shape || options.side != self.options?.side || options.edge != self.options?.edge
        self.options = options
        let across = scrollsAcross
        let inset = isGrid ? Self.gridInset : Self.inset
        let spacing = sidebar ? Self.sidebarSpacing : options.spacing
        flow.scrollDirection = across ? .horizontal : .vertical
        flow.minimumLineSpacing = spacing
        flow.minimumInteritemSpacing = spacing
        flow.sectionInset = sidebar
            ? NSEdgeInsets(top: 0, left: Self.sidebarInset, bottom: Self.sidebarInset, right: Self.sidebarInset)
            : NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        flow.leading = isGrid && (options.shape == .fit || options.shape == .fill)
        hasHorizontalScroller = across
        hasVerticalScroller = !across
        regeometry()
        if reshaped { refreshVisible() }
        invalidate()
        scrollPending = true
        needsLayout = true
    }

    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }

    private var scrollsAcross: Bool { !isGrid && options?.horizontal != false }

    var sidebar: Bool { !isGrid && options?.edge == .left }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self)
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            center.addObserver(self, selector: #selector(keyChanged), name: name, object: window)
        }
        if let split = enclosingSplit {
            center.addObserver(self, selector: #selector(splitResized), name: NSSplitView.didResizeSubviewsNotification, object: split)
        }
        if regeometry() { invalidate() }
        keyChanged()
        if isGrid {
            earlier = window.firstResponder
            window.makeFirstResponder(collection)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        guard isGrid, newWindow == nil, let window, let responder = window.firstResponder as? NSView, responder.isDescendant(of: self) else { return }
        window.makeFirstResponder(earlier.flatMap { $0 === window || ($0 as? NSView)?.window === window ? $0 : nil })
    }

    func leave() {
        if !isGrid { gallery.sidebarWidth = nil }
        guard reports else { return }
        gallery.displayed = []
        gallery.prefetched = []
    }

    private var reports: Bool { isGrid == gallery.showsContactSheet }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        regeometry()
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { scrollPending = true }
        super.setFrameSize(newSize)
    }

    override func layout() {
        if sidebar, bounds.width >= Self.sidebarMinimum, bounds.width != paneWidth {
            paneWidth = bounds.width
            if regeometry() { invalidate() }
        }
        super.layout()
        if scrollPending { scrollToShown() }
        if sidebar, let split = enclosingSplit, let pane = pane(in: split) {
            let reserved = pane.frame.width + split.dividerThickness
            if gallery.sidebarWidth != reserved { gallery.sidebarWidth = reserved }
            if bounds.width >= Self.sidebarMinimum { paneInset = pane.frame.width - bounds.width }
        }
    }

    private var enclosingSplit: NSSplitView? {
        var view = superview
        while let current = view {
            if let split = current as? NSSplitView { return split }
            view = current.superview
        }
        return nil
    }

    private func pane(in split: NSSplitView) -> NSView? {
        split.arrangedSubviews.first { isDescendant(of: $0) }
    }

    @objc private func splitResized(_ note: Notification) {
        guard sidebar, (note.userInfo?["NSSplitViewUserResizeKey"] as? NSNumber)?.intValue == 1,
              let split = note.object as? NSSplitView, let pane = pane(in: split) else { return }
        let scale = window?.backingScaleFactor ?? 2
        let width = Double(((pane.frame.width - paneInset) * scale).rounded() / scale)
        guard GalleryOptions.sidebarWidth.accepts(width) else { return }
        if pendingWidth == nil {
            RunLoop.main.perform(inModes: [.default]) { [weak self] in
                MainActor.assumeIsolated { self?.savePendingWidth() }
            }
        }
        pendingWidth = width
    }

    private func savePendingWidth() {
        guard let width = pendingWidth else { return }
        pendingWidth = nil
        guard GalleryOptions.sidebarWidth.read(defaults) != width else { return }
        defaults.set(width, forKey: GalleryOptions.sidebarWidth.key)
    }

    func tile(at index: Int) -> GalleryTile? {
        guard listed.indices.contains(index), let path = source.indexPath(for: listed[index]) else { return nil }
        return (collection.item(at: path) as? GalleryItem)?.tile
    }

    func frame(ofItemAt index: Int) -> CGRect? {
        guard listed.indices.contains(index), let path = source.indexPath(for: listed[index]) else { return nil }
        collection.layoutSubtreeIfNeeded()
        return collection.layoutAttributesForItem(at: path)?.frame
    }

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> NSSize {
        gallery.geometry.cell(aspect: aspects.indices.contains(indexPath.item) ? aspects[indexPath.item] : 1)
    }

    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        if reports, let url = (item as? GalleryItem)?.tile.url { gallery.displayed.insert(url) }
    }

    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        if reports, let url = (item as? GalleryItem)?.tile.url { gallery.displayed.remove(url) }
    }

    func collectionView(_ collectionView: NSCollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        if reports { gallery.prefetched.formUnion(indexPaths.compactMap { source.itemIdentifier(for: $0) }) }
    }

    func collectionView(_ collectionView: NSCollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        if reports { gallery.prefetched.subtract(indexPaths.compactMap { source.itemIdentifier(for: $0) }) }
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard isGrid, let target = indexPaths.first.flatMap(index(of:)) else { return }
        gallery.selection = target
    }

    private func list(_ files: [URL]) {
        listed = files
        var seen: Set<String> = []
        var snapshot = NSDiffableDataSourceSnapshot<Int, URL>()
        snapshot.appendSections([0])
        let items = files.filter { seen.insert($0.path).inserted }
        aspects = items.map(aspect(of:))
        snapshot.appendItems(items)
        source.apply(snapshot, animatingDifferences: false)
        select()
    }

    private func move(to index: Int) {
        shownIndex = index
        select()
    }

    private func select() {
        shownPath = listed.indices.contains(shownIndex) ? listed[shownIndex].path : nil
        for case let item as GalleryItem in collection.visibleItems() {
            item.tile.isShown = item.tile.url?.path == shownPath
        }
        if isGrid, listed.indices.contains(shownIndex), let path = source.indexPath(for: listed[shownIndex]), collection.selectionIndexPaths != [path] {
            collection.selectionIndexPaths = [path]
        }
        scrollToShown()
    }

    private func scrollToShown() {
        scrollPending = true
        guard window != nil, bounds.width > 0, bounds.height > 0, let frame = frame(ofItemAt: shownIndex) else { return }
        scrollPending = false
        collection.scrollToVisible(frame.insetBy(dx: -8, dy: -8))
    }

    private func index(of path: IndexPath) -> Int? {
        guard let url = source.itemIdentifier(for: path) else { return nil }
        return listed.firstIndex { $0.path == url.path }
    }

    private func menu(at path: IndexPath?) -> NSMenu {
        guard let url = path.flatMap({ source.itemIdentifier(for: $0) }) else {
            openMenu = nil
            markMenuTarget(nil)
            return isGrid ? GalleryMenu.grid(defaults) : GalleryMenu.background(defaults, viewer: viewer)
        }
        let menu = GalleryMenu.item(
            for: url, actions: actions, desktop: GalleryDesktop(picture: desktopPicture, editor: editor, defaults: defaults, window: window)
        )
        menu.delegate = self
        openMenu = menu
        markMenuTarget(url.path)
        return menu
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === openMenu else { return }
        openMenu = nil
        markMenuTarget(nil)
    }

    private func markMenuTarget(_ path: String?) {
        menuPath = path
        for case let item as GalleryItem in collection.visibleItems() {
            item.tile.isMenuTarget = path != nil && item.tile.url?.path == path
        }
    }

    private func startDrag(from path: IndexPath, event: NSEvent) {
        guard let url = source.itemIdentifier(for: path), !viewer.isWaiting(url), let frame = collection.layoutAttributesForItem(at: path)?.frame else { return }
        beginDrag(GalleryDrag.item(for: url, thumbnail: gallery.thumbnail(of: url), frame: frame), event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard !isGrid else { return super.scrollWheel(with: event) }
        let move = wheel.move(
            for: event, wheel: GalleryOptions.galleryWheel.read(defaults), scrolling: KeymapOptions.scrolling.read(defaults),
            horizontal: options?.horizontal != false
        )
        switch move {
        case .pass:
            super.scrollWheel(with: event)
        case .scroll(let distance):
            let target = NSRect(origin: NSPoint(x: contentView.bounds.minX + distance, y: contentView.bounds.minY), size: contentView.bounds.size)
            contentView.scroll(to: contentView.constrainBoundsRect(target).origin)
            reflectScrolledClipView(contentView)
        case .step(let direction):
            if direction > 0 { viewer.next() } else if direction < 0 { viewer.previous() }
        }
    }

    private func clicked(_ path: IndexPath, count: Int) {
        guard let target = index(of: path) else { return }
        if isGrid {
            gallery.selection = target
            if count == 2 { openSelection() }
            return
        }
        let index = viewer.index
        guard target != index else { return }
        viewer.go(to: target, forward: target > index)
    }

    func openSelection() {
        guard isGrid else { return }
        let target = gallery.selection
        let index = viewer.index
        gallery.showContactSheet(false)
        if target != index, listed.indices.contains(target) { viewer.go(to: target, forward: target > index) }
    }

    private func changed(_ change: GalleryModel.Change) {
        for index in change.indexes {
            guard let tile = tile(at: index), let url = tile.url else { continue }
            tile.show(url, look(of: url))
            cellUpdates += 1
        }
        if change.sizes {
            for index in change.indexes where listed.indices.contains(index) {
                guard let path = source.indexPath(for: listed[index]), aspects.indices.contains(path.item) else { continue }
                aspects[path.item] = aspect(of: listed[index])
            }
        }
        if change.sizes, let shape = options?.shape, shape == .fit || shape == .fill {
            scrollPending = scrollPending || (!needsLayout && shownIsInView)
            invalidate()
            needsLayout = true
        }
    }

    private func aspect(of url: URL) -> CGFloat {
        aspectReads += 1
        return GalleryGeometry.aspect(of: gallery.facts(of: url)?.pixelSize)
    }

    private var shownIsInView: Bool {
        frame(ofItemAt: shownIndex).map { collection.visibleRect.contains($0) } ?? false
    }

    private func configure(_ tile: GalleryTile, _ url: URL) {
        tile.labelColors = labelColors
        tile.timeZone = timeZone
        tile.locale = locale
        tile.windowIsKey = window?.isKeyWindow ?? false
        tile.isShown = url.path == shownPath
        tile.isMenuTarget = url.path == menuPath
        tile.show(url, look(of: url))
    }

    private func look(of url: URL) -> GalleryTile.Look {
        GalleryTile.Look(
            image: gallery.thumbnail(of: url), facts: gallery.facts(of: url), failure: gallery.failure(of: url),
            motion: gallery.hasMotion(url), video: viewer.lister.isVideo(url),
            shape: options?.shape ?? GalleryOptions.stripShape.fallback, side: options?.side ?? GalleryOptions.stripItemSize.fallback,
            place: viewer.archiveURL?.lastPathComponent, modified: viewer.archivePage(at: url)?.modified, labelled: sidebar
        )
    }

    private func refreshVisible() {
        for case let item as GalleryItem in collection.visibleItems() {
            if let url = item.tile.url { item.tile.show(url, look(of: url)) }
        }
    }

    @discardableResult
    private func regeometry() -> Bool {
        guard let options, let scale = window?.backingScaleFactor else { return false }
        let pad = sidebar ? CGSize(width: 2 * GalleryTile.inset, height: GalleryTile.nameBand + GalleryTile.inset) : .zero
        let width = paneWidth ?? GalleryOptions.sidebarWidth.read(defaults)
        let side = sidebar ? ((width - 2 * Self.sidebarInset - pad.width) * scale).rounded() / scale : options.side
        let next = GalleryGeometry(shape: options.shape, side: side, axis: isGrid || options.horizontal ? .horizontal : .vertical, scale: scale, pad: pad)
        guard next != gallery.geometry else { return false }
        gallery.geometry = next
        return true
    }

    private func invalidate() {
        flow.invalidateLayout()
        layoutInvalidations += 1
    }

    @objc private func keyChanged() {
        let key = window?.isKeyWindow ?? false
        for case let item as GalleryItem in collection.visibleItems() { item.tile.windowIsKey = key }
    }
}

final class GalleryFlow: NSCollectionViewFlowLayout {
    var leading = false

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard leading else { return super.layoutAttributesForElements(in: rect) }
        return packed(around: rect).filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        let item = super.layoutAttributesForItem(at: indexPath)
        guard leading, let item else { return item }
        return packed(around: item.frame).first { $0.indexPath == indexPath } ?? item
    }

    private func packed(around rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        let rows = NSRect(x: 0, y: rect.minY, width: max(collectionViewContentSize.width, rect.maxX), height: rect.height)
        var x = sectionInset.left
        var row = -CGFloat.infinity
        let found = super.layoutAttributesForElements(in: rows).sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
        return found.compactMap { found in
            guard let item = found.copy() as? NSCollectionViewLayoutAttributes else { return nil }
            guard item.representedElementCategory == .item else { return item }
            if item.frame.minY != row {
                row = item.frame.minY
                x = sectionInset.left
            }
            item.frame.origin.x = x
            x += item.frame.width + minimumInteritemSpacing
            return item
        }
    }
}
