import AppKit
import Combine
import Foundation
import MacLensInterface

@MainActor
final class ViewerWindows: NSObject {
    static let sceneID = "viewer"
    static let defaultSize = CGSize(width: 1260, height: 800)

    enum Request: Equatable {
        case window([URL])
        case tab(host: NSWindow)
    }

    private struct Entry {
        let id: ViewerID
        weak var model: ViewerModel?
        weak var window: NSWindow?
        var fits = false
        var lastFit: (asked: CGRect, given: CGRect)?
        var screen: WindowFit.Screen?
        weak var seenTab: NSWindow?
        var tabWatch: AnyObject?
        var follows: [AnyCancellable] = []
        var target: CGRect?
    }

    private struct FitOptions: Equatable {
        let fits: Bool
        let margin: Double
        let centered: Bool
        let floats: Bool

        init(_ defaults: UserDefaults) {
            fits = WindowsOptions.fitsWindow.read(defaults)
            margin = WindowsOptions.windowMargin.read(defaults)
            centered = WindowsOptions.keepsWindowCentered.read(defaults)
            floats = WindowsOptions.floatsOnTop.read(defaults)
        }
    }

    var open: (@MainActor () -> Void)?
    var chooseFiles: (@MainActor () -> [URL])?
    var makeViewer: (@MainActor () -> ViewerModel)?
    var nextTurn: @MainActor (@escaping @MainActor () -> Void) -> Void = { work in Task { work() } }
    var after: @MainActor (Duration, @escaping @MainActor () -> Void) -> Void = { delay, work in
        Task {
            try? await Task.sleep(for: delay)
            work()
        }
    }
    var tab: @MainActor (NSWindow, NSWindow) -> Void = { host, new in
        if let group = host.tabGroup { group.addWindow(new) } else { host.addTabbedWindow(new, ordered: .above) }
    }
    var show: @MainActor (NSWindow) -> Void = { window in
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }
    var release: (@MainActor (ViewerID) -> Void)?
    var isUntitled: @MainActor (URL) -> Bool = { _ in false }
    var facts: @MainActor (NSWindow) -> WindowFacts = { WindowFacts(of: $0) }
    var mainScreen: @MainActor () -> WindowFit.Screen? = { NSScreen.main.map(WindowFit.Screen.init(of:)) }
    var buttonDown: @MainActor () -> Bool = { NSEvent.pressedMouseButtons != 0 }
    var place: @MainActor (NSWindow, CGRect) -> Void = { $0.setFrame($1, display: false, animate: false) }
    var centre: @MainActor (NSWindow) -> Void = { $0.center() }
    var screens: @MainActor () -> [CGRect] = { NSScreen.screens.map(\.visibleFrame) }
    var cascade: @MainActor (NSWindow, NSWindow) -> Void = { window, key in
        window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: key.frame.minX, y: key.frame.maxY)))
    }
    var placesWindows = MacLensApp.launchesEngine(in: MacLensApp.launchEnvironment)
    lazy var holds = MacLensApp.launchesEngine(in: MacLensApp.launchEnvironment) && WelcomeOptions.showsAtLaunch(defaults)
    var selectedTab: @MainActor (NSWindow) -> NSWindow? = { $0.tabGroup?.selectedWindow }
    var tabs: @MainActor (NSWindow) -> [NSWindow] = { $0.tabbedWindows ?? [$0] }
    var watchTabs: @MainActor (NSWindow, @escaping @MainActor @Sendable () -> Void) -> AnyObject? = { window, changed in
        window.tabGroup?.observe(\.selectedWindow) { _, _ in MainActor.assumeIsolated(changed) }
    }
    let defaults: UserDefaults
    private let galleries = NSMapTable<ViewerModel, GalleryModel>.weakToWeakObjects()
    private let held = NSHashTable<NSWindow>.weakObjects()
    private var entries: [Entry] = []
    private(set) var requests: [Request] = []
    private var afterAttach: [@MainActor () -> Void] = []
    private var prepared: (model: ViewerModel, taken: Bool)?
    private var preparedOthers: [URL] = []
    private(set) var attachedOnce = false
    private var opensAtOnce = false
    private(set) var routed = false
    private var launchOver = false
    private var launchEnds: (@MainActor () -> Void)?
    private weak var launchModel: ViewerModel?
    private var launchReopen: (@MainActor (ViewerModel) -> Void)?
    private var applied: FitOptions
    private var following: AnyCancellable?
    private var terminating = false
    private var closing: [NSWindow]?

    init(defaults: UserDefaults = .standard, center: NotificationCenter = .default) {
        self.defaults = defaults
        applied = FitOptions(defaults)
        super.init()
        center.addObserver(self, selector: #selector(becameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(willClose(_:)), name: NSWindow.willCloseNotification, object: nil)
        center.addObserver(self, selector: #selector(liveResizeStarts(_:)), name: NSWindow.willStartLiveResizeNotification, object: nil)
        center.addObserver(self, selector: #selector(cameBack(_:)), name: NSWindow.didDeminiaturizeNotification, object: nil)
        center.addObserver(self, selector: #selector(cameBack(_:)), name: NSWindow.didExitFullScreenNotification, object: nil)
        center.addObserver(self, selector: #selector(screenChanged(_:)), name: NSWindow.didChangeScreenNotification, object: nil)
        center.addObserver(self, selector: #selector(moved(_:)), name: NSWindow.didMoveNotification, object: nil)
        center.addObserver(self, selector: #selector(resized(_:)), name: NSWindow.didResizeNotification, object: nil)
        center.addObserver(self, selector: #selector(resizeEnded(_:)), name: NSWindow.didEndLiveResizeNotification, object: nil)
        center.addObserver(self, selector: #selector(quits(_:)), name: NSApplication.willTerminateNotification, object: nil)
        following = defaults.changes { [weak self] in self?.followOptions() }
    }

    func attach(_ model: ViewerModel, to window: NSWindow) {
        guard !entries.contains(where: { $0.window === window }) else { return }
        window.tabbingIdentifier = Self.sceneID
        window.isRestorable = false
        let onScreen = entries.lazy.compactMap(\.window).first { $0.isVisible && !$0.isMiniaturized }
        entries.insert(Entry(id: model.windows.id, model: model, window: window, fits: WindowsOptions.fitsWindow.read(defaults), screen: facts(window).screen), at: 0)
        noteUse()
        window.level = WindowsOptions.floatsOnTop.read(defaults) ? .floating : .normal
        if holds { hold(window) }
        opensAtOnce = true
        let first = !attachedOnce
        if first {
            attachedOnce = true
            launchModel = model
        }
        var files: [URL] = []
        var others: [URL] = []
        var joined = false
        var openedEarly = false
        var dropped: ViewerModel?
        let passesPrepared = prepared.map { $0.taken && $0.model !== model } ?? false
        let next = passesPrepared ? 1 : 0
        if requests.indices.contains(next) {
            if let ready = prepared, !passesPrepared {
                prepared = nil
                if ready.model === model { openedEarly = true } else { dropped = ready.model }
                if openedEarly { others = preparedOthers }
                preparedOthers = []
            }
            (files, joined) = claim(requests.remove(at: next), window)
        } else if let onScreen {
            join(onScreen, window)
            joined = true
        }
        if !files.isEmpty {
            hold(window)
            after(.milliseconds(500)) { [weak self, weak window] in
                if let self, let window { reveal(window) }
            }
        }
        if !joined, placesWindows { placeNew(window) }
        model.opensGroup = { [weak self] in self?.route($0) }
        watchSelection(of: window)
        if let index = entries.firstIndex(where: { $0.window === window }) { entries[index].seenTab = selectedTab(window) }
        afterAttach.append { [self] in
            model.windows.showsStrip = GalleryOptions.showsThumbnails.read(model.defaults)
            follow(model, in: window)
            if !facts(window).isZoomed { holdFit(window) }
            if !openedEarly { load(files, in: model) }
            away(others)
            if let dropped { drop(dropped, after: model) }
            reopenAtLaunch()
        }
        nextTurn { [self] in runAfterAttach() }
    }

    func route(_ urls: [URL]) {
        guard let first = urls.first else { return }
        runAfterAttach()
        routed = true
        let group = Self.isGroup(urls)
        if group, let (_, window) = viewers.first(where: { $0.0.lists(urls) }) {
            bringForward(window)
            return
        }
        let target = group ? viewers.first { Self.showsNothing($0.0) } : viewers.first { $0.0.showsFile(first) } ?? lastUsed
        guard let (model, window) = target else { return viewers.isEmpty ? routeWithNoWindow(urls) : request(.window(urls)) }
        let shown = !group && model.showsFile(first)
        let opens: @MainActor () -> Void = { [self] in
            if !shown { load(urls, in: model) }
            bringForward(window)
        }
        guard !shown, model.asksToLeaveForNewestOpen(opens) else { return opens() }
        bringForward(window)
    }

    private func bringForward(_ window: NSWindow) {
        if !holds, !held.contains(window) { show(window) }
    }

    func dropped(_ urls: [URL], on model: ViewerModel) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard let first = files.first, Self.isGroup(files) || !model.showsFile(first) else { return false }
        let named = files.filter { !isUntitled($0) }
        if model.folders.chosen != nil || !named.isEmpty && model.folder != nil && !model.files.isEmpty {
            away(files.filter { isUntitled($0) })
            model.add(named) { [weak self] in self?.away($0) }
            return true
        }
        let opens: @MainActor () -> Void = { [self] in load(files, in: model) }
        if !model.asksToLeave(opens) { opens() }
        return true
    }

    private static func isGroup(_ urls: [URL]) -> Bool {
        Set(urls.map(\.standardizedFileURL.path)).count > 1
    }

    private func load(_ urls: [URL], in model: ViewerModel, elsewhere: (@MainActor ([URL]) -> Void)? = nil) {
        let leftovers = elsewhere ?? { [weak self] in self?.away($0) }
        let untitled = urls.filter { isUntitled($0) }
        let named = urls.filter { !isUntitled($0) }
        if named.count > 1 {
            model.open(named, elsewhere: leftovers)
        } else if let one = named.first {
            model.open(one)
        } else if let one = untitled.first {
            model.adoptUntitled(one)
        }
        leftovers(named.isEmpty ? Array(untitled.dropFirst()) : untitled)
    }

    private func away(_ urls: [URL]) {
        for url in urls { request(.window([url])) }
    }

    func takePrepared() -> ViewerModel? {
        guard let ready = prepared, !ready.taken else { return nil }
        prepared?.taken = true
        return ready.model
    }

    func newWindow() {
        request(.window([]))
    }

    func newTab() {
        let windows = entries.compactMap(\.window)
        guard let host = windows.first(where: \.isKeyWindow) ?? windows.first else { return newWindow() }
        request(.tab(host: host))
    }

    func choose(_ action: @escaping @MainActor (ViewerModel) -> Void = { $0.choose() }) {
        guard !holds else { return }
        if let (model, window) = lastUsed {
            show(window)
            action(model)
        } else if let files = chooseFiles?() {
            route(files)
        }
    }

    func releaseHold() {
        guard holds else { return }
        holds = false
        for window in held.allObjects { unhold(window) }
        if let (_, window) = lastUsed { show(window) }
    }

    func strip(_ gallery: GalleryModel, for viewer: ViewerModel) {
        galleries.setObject(gallery, forKey: viewer)
    }

    func gallery(of viewer: ViewerModel) -> GalleryModel? {
        galleries.object(forKey: viewer)
    }

    var mainViewer: ViewerModel? {
        holds ? nil : lastUsed?.0
    }

    func fitKeyWindow() {
        if let keyWindow { fit(keyWindow, byHand: true) }
    }

    func centerKeyWindow() {
        if let keyWindow { centre(keyWindow) }
    }

    func closeKeyWindow() {
        guard let keyWindow else { return }
        let tabs = keyWindow.tabbedWindows ?? [keyWindow]
        let asking = tabs.filter { tab in entries.first { $0.window === tab }?.model.map(Self.asksToClose) == true }
        for tab in tabs where !asking.contains(tab) { tab.performClose(nil) }
        close(asking[...])
    }

    private func close(_ tabs: ArraySlice<NSWindow>) {
        guard let tab = tabs.first else { return }
        let next = tabs.dropFirst()
        guard let model = entries.first(where: { $0.window === tab })?.model else { return close(next) }
        if tab.isMiniaturized || selectedTab(tab).map({ $0 !== tab }) == true { show(tab) }
        let closes: @MainActor () -> Void = { [weak self] in
            tab.performClose(nil)
            self?.close(next)
        }
        if !model.asksToLeaveForClose(closes) { closes() }
    }

    func holdsClose(_ tab: NSWindow) -> Bool {
        guard Availability.systemClosesTabGroups, tabs(tab).count > 1 else { return false }
        guard closing != nil || tab.isMiniaturized || selectedTab(tab).map({ $0 !== tab }) == true else { return false }
        if closing == nil {
            closing = []
            nextTurn { [self] in
                let held = closing ?? []
                closing = nil
                guard let first = held.first else { return }
                close(tabs(first).filter(held.contains)[...])
            }
        }
        closing?.append(tab)
        return true
    }

    private static func asksToClose(_ model: ViewerModel) -> Bool {
        model.edit.edited != nil || model.holdsOnlyCopy || model.turnsUnsaved
    }

    func finishLaunching(windowComing: Bool, reopen: @escaping @MainActor (ViewerModel) -> Void) {
        runAfterAttach()
        let opens = !opensAtOnce && !windowComing && !requests.isEmpty
        if !windowComing { opensAtOnce = true }
        launchReopen = reopen
        if opens { open?() }
        reopenAtLaunch()
    }

    func whenLaunchEnds(_ work: @escaping @MainActor () -> Void) {
        if launchOver { nextTurn(work) } else { launchEnds = work }
    }

    func endLaunch() {
        launchOver = true
        guard let work = launchEnds else { return }
        launchEnds = nil
        nextTurn(work)
    }

    private func hold(_ window: NSWindow) {
        held.add(window)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.styleMask.remove(.closable)
    }

    private func unhold(_ window: NSWindow) {
        held.remove(window)
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        window.styleMask.insert(.closable)
    }

    private func reveal(_ window: NSWindow) {
        guard !holds, held.contains(window) else { return }
        unhold(window)
        show(window)
    }

    private var keyWindow: NSWindow? {
        entries.lazy.compactMap(\.window).first(where: \.isKeyWindow)
    }

    private var viewers: [(ViewerModel, NSWindow)] {
        entries.compactMap { entry in entry.model.flatMap { model in entry.window.map { (model, $0) } } }
    }

    private var lastUsed: (ViewerModel, NSWindow)? {
        viewers.first
    }

    private func noteUse() {
        let front = lastUsed?.0
        for entry in entries { entry.model?.noteUse(inUse: entry.model === front) }
    }

    private static func showsNothing(_ model: ViewerModel) -> Bool {
        guard case .empty = model.content else { return false }
        return model.opening == nil
    }

    private func routeWithNoWindow(_ urls: [URL]) {
        if let waiting = requests.firstIndex(where: { if case .window = $0 { true } else { false } }) {
            requests[waiting] = .window(urls)
            if let ready = prepared { openPrepared(urls, in: ready.model) }
            return
        }
        if requests.isEmpty, !urls.contains(where: { isUntitled($0) }) { prepare(urls) }
        requests.append(.window(urls))
        if opensAtOnce { open?() }
    }

    private func prepare(_ urls: [URL]) {
        guard WindowsOptions.fitsWindow.read(defaults), let screen = startScreen(), let model = makeViewer?() else { return }
        model.hold(WindowFit.heldBox(on: screen, margin: WindowsOptions.windowMargin.read(defaults)))
        prepared = (model, false)
        openPrepared(urls, in: model)
    }

    private func openPrepared(_ urls: [URL], in model: ViewerModel) {
        preparedOthers = []
        load(urls, in: model) { [weak self, weak model] others in
            guard let self, let model else { return }
            if entries.contains(where: { $0.model === model }) { away(others) } else if prepared?.model === model { preparedOthers = others }
        }
    }

    private func startScreen() -> WindowFit.Screen? {
        guard let screen = mainScreen() else { return nil }
        let margin = WindowsOptions.windowMargin.read(defaults)
        let remembered = placesWindows ? WindowsOptions.viewerFrame.read(defaults) : ""
        let saved = WindowMemory.restored(remembered, screens: screens())
        guard remembered.isEmpty || saved != nil else { return nil }
        let start = saved?.size ?? Self.defaultSize
        guard start.width < screen.visible.width - 2 * margin, start.height < screen.visible.height - 2 * margin,
              saved.map(screen.visible.contains) ?? true else { return nil }
        return screen
    }

    private func drop(_ prepared: ViewerModel, after model: ViewerModel) {
        prepared.opening?.cancel()
        prepared.loading?.cancel()
        Task { [self] in
            await prepared.opening?.value
            prepared.loading?.cancel()
            await prepared.loading?.value
            await model.opening?.value
            release?(prepared.windows.id)
        }
    }

    private func request(_ request: Request) {
        requests.append(request)
        open?()
    }

    private func claim(_ next: Request, _ window: NSWindow) -> (files: [URL], joined: Bool) {
        switch next {
        case .window(let urls):
            return (urls, false)
        case .tab(let host):
            guard entries.contains(where: { $0.window === host }) else { return ([], false) }
            if host.isMiniaturized { show(host) }
            join(host, window)
            return ([], true)
        }
    }

    private func placeNew(_ window: NSWindow) {
        let others = entries.dropFirst().compactMap(\.window)
        if let beside = others.first(where: \.isKeyWindow) ?? others.first {
            cascade(window, beside)
            return
        }
        let saved = WindowsOptions.viewerFrame.read(defaults)
        guard !saved.isEmpty else { return }
        guard let frame = WindowMemory.restored(saved, screens: screens()) else { return centre(window) }
        place(window, frame)
        if let index = entries.firstIndex(where: { $0.window === window }) { entries[index].target = frame }
    }

    private func runAfterAttach() {
        let work = afterAttach
        afterAttach = []
        for step in work { step() }
    }

    private func join(_ host: NSWindow, _ window: NSWindow) {
        if host.tabbedWindows?.contains(window) != true { tab(host, window) }
        if let fits = entries.first(where: { $0.window === host })?.fits, let index = entries.firstIndex(where: { $0.window === window }) {
            entries[index].fits = fits
        }
    }

    private func reopenAtLaunch() {
        guard let model = launchModel, let reopen = launchReopen else { return }
        launchModel = nil
        launchReopen = nil
        if !routed { reopen(model) }
    }

    private func follow(_ model: ViewerModel, in window: NSWindow) {
        guard let index = entries.firstIndex(where: { $0.window === window }) else { return }
        entries[index].follows = [
            model.$content.sink { [weak self, weak window, weak model] content in
                guard let self else { return }
                guard content.endsAnOpen else { return }
                endLaunch()
                guard let window else { return }
                if let model, case .picture(let decoded, _) = content { fit(window, picture: model.pairPointSize(beside: decoded)) }
                reveal(window)
            },
            model.$problem.compactMap { $0 }.sink { [weak self, weak window] _ in
                guard let self else { return }
                endLaunch()
                if let window { reveal(window) }
            },
            model.$orientation.dropFirst().sink { [weak self, weak window] _ in
                Task { [weak self, weak window] in
                    guard let self, let window else { return }
                    turned(window)
                }
            },
        ]
    }

    private func turned(_ window: NSWindow) {
        guard let model = entries.first(where: { $0.window === window })?.model, case .picture(_, let request) = model.content,
              model.showsFile(request.url), request.page == model.page else { return }
        fit(window)
    }

    private func fit(_ window: NSWindow, picture: CGSize? = nil, centered: Bool = false, byHand: Bool = false) {
        guard let entry = entries.first(where: { $0.window === window }), let model = entry.model, entry.fits || byHand,
              let points = picture ?? Self.pointSize(of: model) else { return }
        let read = facts(window)
        guard let screen = read.screen, !read.isMiniaturized, !read.isFullScreen else { return }
        guard (selectedTab(window) ?? window) === window else { return holdFit(window) }
        var anchor = read.frame
        if let last = entry.lastFit, last.given == read.frame {
            anchor = last.asked
        } else if read.isZoomed, !byHand {
            return
        }
        holdFit(window)
        let turned = model.orientation.swapsSides ? CGSize(width: points.height, height: points.width) : points
        let target = WindowFit.frame(
            picture: turned,
            screen: screen,
            margin: WindowsOptions.windowMargin.read(defaults),
            chrome: read.chrome,
            reserved: reserved(in: model),
            enlarges: ZoomOptions.enlargesSmallPictures.read(defaults),
            current: anchor,
            centered: centered || WindowsOptions.keepsWindowCentered.read(defaults)
        )
        guard target != anchor else { return }
        place(window, target)
        if let index = entries.firstIndex(where: { $0.window === window }) { entries[index].lastFit = (target, facts(window).frame) }
    }

    private func holdFit(_ window: NSWindow) {
        guard let entry = entries.first(where: { $0.window === window }), entry.fits, let model = entry.model else { return }
        let read = facts(window)
        guard !read.isFullScreen, let screen = read.screen ?? mainScreen() else { return }
        model.hold(WindowFit.heldBox(on: screen, margin: WindowsOptions.windowMargin.read(defaults)))
    }

    private static func pointSize(of model: ViewerModel) -> CGSize? {
        guard case .picture(let decoded, _) = model.content else { return nil }
        return model.pairPointSize(beside: decoded)
    }

    private func reserved(in model: ViewerModel) -> CGSize {
        let on = StatusFacts.on(showsStatusBar: ViewToolsOptions.showsStatusBar.read(defaults), interfaceHidden: ViewToolsOptions.interfaceHidden.read(defaults))
        let bar = StatusFacts.drawn(on: on, hasContent: true, fullScreen: false, slideshowRuns: model.windows.slideshowRuns) ? StatusFacts.height : 0
        let strip = stripReserved(in: model)
        return CGSize(width: strip.width, height: strip.height + bar)
    }

    private func stripReserved(in model: ViewerModel) -> CGSize {
        guard model.windows.showsStrip == true, let gallery = gallery(of: model), gallery.isShown else { return .zero }
        switch GalleryOptions.galleryEdge.read(defaults) {
        case .bottom, .top:
            guard !ViewToolsOptions.interfaceHidden.read(defaults) else { return .zero }
            return CGSize(width: 0, height: GalleryBand.band(for: GalleryOptions.stripItemSize.read(defaults)))
        case .left:
            guard GalleryBand.sidebarShows(gallery: gallery, viewer: model, defaults: defaults) else { return .zero }
            return CGSize(width: gallery.sidebarWidth ?? GalleryOptions.sidebarWidth.read(defaults), height: 0)
        }
    }

    private func followOptions() {
        let now = FitOptions(defaults)
        guard now != applied else { return }
        let was = applied
        applied = now
        let windows = entries.compactMap(\.window)
        if now.floats != was.floats {
            for window in windows { window.level = now.floats ? .floating : .normal }
        }
        if now.fits != was.fits {
            for index in entries.indices { entries[index].fits = now.fits }
            if !now.fits { for model in entries.compactMap(\.model) + [prepared?.model].compactMap({ $0 }) { model.hold(nil) } }
        }
        guard now.fits, now.fits != was.fits || now.margin != was.margin || now.centered != was.centered else { return }
        for window in windows {
            holdFit(window)
            fit(window, centered: !was.fits)
        }
    }

    private func watchSelection(of window: NSWindow) {
        guard let index = entries.firstIndex(where: { $0.window === window }) else { return }
        entries[index].tabWatch = watchTabs(window) { [weak self, weak window] in
            if let self, let window { selectionChanged(seenBy: window) }
        }
    }

    private func selectionChanged(seenBy window: NSWindow) {
        guard let index = entries.firstIndex(where: { $0.window === window }), let selected = selectedTab(window), selected !== entries[index].seenTab else { return }
        for other in entries.indices where entries[other].window.flatMap(selectedTab) === selected { entries[other].seenTab = selected }
        fit(selected)
    }

    @objc private func liveResizeStarts(_ note: Notification) {
        guard let index = index(of: note), buttonDown(), let window = entries[index].window, !facts(window).isFullScreen else { return }
        let shared = tabs(window)
        for index in entries.indices where entries[index].fits && shared.contains(where: { $0 === entries[index].window }) {
            entries[index].fits = false
            entries[index].model?.hold(nil)
        }
    }

    @objc private func cameBack(_ note: Notification) {
        guard let index = index(of: note), let window = entries[index].window else { return }
        fit(window)
    }

    @objc private func screenChanged(_ note: Notification) {
        guard let index = index(of: note), let window = entries[index].window else { return }
        let screen = facts(window).screen
        guard screen != entries[index].screen else { return }
        entries[index].screen = screen
        holdFit(window)
        if !buttonDown() { fit(window) }
    }

    @objc private func becameKey(_ note: Notification) {
        guard let index = index(of: note) else { return }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: 0)
        noteUse()
        guard let window = entry.window else { return }
        watchSelection(of: window)
        guard let target = entry.target else { return }
        entries[0].target = nil
        if !entry.fits, facts(window).frame != target { place(window, target) }
    }

    @objc private func moved(_ note: Notification) {
        if !buttonDown() { rememberKey(note) }
    }

    @objc private func resized(_ note: Notification) {
        guard let window = note.object as? NSWindow, !window.inLiveResize else { return }
        rememberKey(note)
    }

    @objc private func resizeEnded(_ note: Notification) {
        rememberKey(note)
    }

    @objc private func quits(_ note: Notification) {
        if let window = entries.first?.window { remember(window) }
        terminating = true
    }

    @objc private func willClose(_ note: Notification) {
        guard let index = index(of: note) else { return }
        if index == 0, let window = entries[index].window { remember(window) }
        let closed = entries.remove(at: index)
        noteUse()
        closed.model?.noFitWillCome()
        closed.model?.cancelWork()
        closed.model.flatMap(gallery(of:))?.isActive = false
        release?(closed.id)
    }

    private func rememberKey(_ note: Notification) {
        guard let index = index(of: note), let window = entries[index].window, window.isKeyWindow else { return }
        remember(window)
    }

    private func remember(_ window: NSWindow) {
        guard placesWindows, !terminating else { return }
        let read = facts(window)
        guard !read.isFullScreen, !read.isZoomed, !read.isMiniaturized else { return }
        let frame = NSStringFromRect(read.frame)
        if frame != WindowsOptions.viewerFrame.read(defaults) { defaults.set(frame, forKey: WindowsOptions.viewerFrame.key) }
    }

    private func index(of note: Notification) -> Int? {
        guard let window = note.object as? NSWindow else { return nil }
        return entries.firstIndex { $0.window === window }
    }
}

extension ViewerModel {
    var showsStrip: Bool {
        get { windows.showsStrip ?? GalleryOptions.showsThumbnails.read(defaults) }
        set {
            windows.showsStrip = newValue
            defaults.set(newValue, forKey: GalleryOptions.showsThumbnails.key)
        }
    }
}

extension ViewerModel.Content {
    var endsAnOpen: Bool {
        switch self {
        case .empty, .loading: false
        default: true
        }
    }
}
