import AppKit
import Combine
import CoreGraphics
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

@MainActor
final class ViewerModel: ObservableObject {
    private enum FirstFit { case waiting, landed, over }

    enum Content {
        case empty
        case loading
        case picture(DecodedImage, request: ImageRequest)
        case cannotOpen(name: String, error: MacLensError)
        case emptyFolder(name: String)
        case video(URL)
    }

    struct Heading: Equatable {
        var title = "MacLens"
        var subtitle = ""
    }

    struct Problem: Equatable {
        enum Kind { case file, folder, otherPictures, download, archive }
        let kind: Kind
        let name: String
        let error: MacLensError
    }

    @Published var files: [URL] = []
    @Published var index = 0
    @Published var page = 0
    @Published var pageCount = 1
    @Published var content = Content.empty {
        willSet {
            fitHeld = false
            if case .picture(let old, _) = content, old.image === standingIn { standingIn = nil }
        }
        didSet {
            endSlowSign()
            firstPictureFitted()
            settle()
        }
    }
    @Published private(set) var slowStep = false
    @Published private(set) var problem: Problem?
    @Published var folder: URL?
    @Published private(set) var heading = Heading()
    @Published var orientation = Orientation()
    @Published var lastFolderChange: FolderChange?
    @Published var lastAttributeChange: Set<URL> = []
    @Published var includesSubfolders = false
    @Published var order = FolderOrder()
    @Published var history = ViewHistory()
    @Published var opened = 0
    @Published var reloads = 0
    var opening: Task<Void, Never>?
    private var unlanded: Task<Void, Never>?
    var loading: Task<Void, Never>?
    private var counting: Task<Void, Never>?
    private var parked: Task<Void, Never>?
    var unfinishedLoad: (lastPage: Bool, relearning: Bool)?
    var watching: Task<Void, Never>?
    var refreshing: Task<Void, Never>?
    var stepping: Task<Void, Never>?
    var presses = 0
    var walking: Task<Void, Never>?
    var settingDesktop: Task<Void, Never>?
    private var following: AnyCancellable?
    var settled = Content.empty
    private var lastMoveTime: TimeInterval = 0
    let stepSignposts = StepSignposts()
    private(set) lazy var menu = ViewerMenu(model: self)
    let resting = CurrentValueSubject<Bool, Never>(true)
    private(set) lazy var restingContent: AnyPublisher<Content, Never> = $content
        .map { [weak self] in self?.resting.value == false ? .loading : $0 }
        .merge(with: resting.dropFirst().filter { $0 }.compactMap { [weak self] _ in self?.content })
        .eraseToAnyPublisher()
    var stepPause: Duration?
    var slowDelay = Duration.milliseconds(150)
    private var slowSigning: Task<Void, Never>?
    var stepClock: @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    private var heldKey = HeldKey()
    private var stepRepeats = false
    private(set) var keyHeld = false
    private var heldRun = false
    private var quickRelease: Bool?
    private(set) var holding: Task<Void, Never>?
    private(set) var releasing: Task<Void, Never>?
    private(set) var reading: WindowMetrics.Reading?
    private let seedReading: WindowMetrics.Reading?
    private var measuredReading: WindowMetrics.Reading?
    private var heldBox: CGSize?
    private var firstFit = FirstFit.waiting
    private var fitHeld = false
    private var standingIn: CGImage?
    var forward = true
    var kept: Set<URL> = []
    var pendingRenamed: [URL: URL] = [:]
    var pendingModified: Set<URL> = []
    var listChanges = 0
    var seeds: [URL: UInt64] = [:]
    var opensGroup: (@MainActor ([URL]) -> Void)?
    let cache: any ImageCaching
    let lister: any FolderListing
    let watcher: any FolderWatching
    let reader: any ArchiveReading
    private let types: [UTType]
    let defaults: UserDefaults
    let messages: MessageModel
    var beep: () -> Void = { NSSound.beep() }
    var stripThumbnail: (URL) -> CGImage? = { _ in nil }
    var chordWindow: () -> NSWindow? = { NSApp.currentEvent?.type == .keyDown ? NSApp.keyWindow : nil }
    @Published var folders = FoldersViewerState()
    @Published var fileActions = FileActionsViewerState()
    @Published var inspector = InspectorViewerState()
    @Published var edit = EditViewerState()
    @Published var windows = WindowsViewerState()
    @Published var archives = ArchivesViewerState()

    init(cache: any ImageCaching, lister: any FolderListing, watcher: any FolderWatching, archives: any ArchiveReading, types: [UTType], defaults: UserDefaults, messages: MessageModel = MessageModel()) {
        self.cache = cache
        self.lister = lister
        self.watcher = watcher
        self.reader = archives
        self.types = types
        self.defaults = defaults
        self.messages = messages
        includesSubfolders = FoldersOptions.includesSubfolders.read(defaults)
        order = FolderOrder(key: FoldersOptions.sortKey.read(defaults), ascending: FoldersOptions.sortAscending.read(defaults))
        seedReading = WindowMetrics.reading(of: NSScreen.main)
        reading = seedReading
        windows.sideBySide = WindowsOptions.opensSideBySide.read(defaults)
        following = defaults.changes { [weak self] in
            self?.followStoredSubfolders()
        }
    }

    deinit { watching?.cancel() }

    var title: String { heading.title }

    var subtitle: String { heading.subtitle }

    var hasPicture: Bool {
        if case .picture = content { return true }
        return false
    }

    func open(_ url: URL, at entry: String? = nil, undoing before: ViewHistory? = nil) {
        let bookPage = pageIndex(of: url, at: entry)
        guard bookPage != index else { return }
        guard !asksToLeave({ self.open(url, at: entry, undoing: before) }) else { return }
        beginOpen()
        if let bookPage { return go(to: bookPage, forward: bookPage > index) }
        startOpening { await self.load(url, at: entry, undoing: before) }
    }

    func beginOpen() {
        endDownload()
        opened += 1
        presses += 1
        opening?.cancel()
        stepping?.cancel()
        loading?.cancel()
        archives.session?.waiting = nil
    }

    func startOpening(_ work: @escaping @MainActor () async -> Void) {
        holding?.cancel()
        holding = nil
        heldRun = false
        endSlowSign()
        releasing?.cancel()
        releasing = nil
        quickRelease = nil
        startLoading()
        opening = Task { await work() }
        unlanded = opening
    }

    func load(_ url: URL, at entry: String? = nil, undoing before: ViewHistory? = nil) async {
        if await lister.isFolder(url) {
            await openFolder(url)
        } else if reader.isArchive(url) {
            await openArchive(url, at: entry, undoing: before)
        } else if !FoldersOptions.showsWholeFolder.read(defaults), folder?.standardizedFileURL.path != root(of: url).standardizedFileURL.path {
            showChosen([url])
        } else {
            await openFile(url)
        }
    }

    func startLoading() {
        switch content {
        case .picture, .loading, .video: break
        default:
            settled = content
            content = .loading
        }
    }

    func dismissProblem() { problem = nil }

    func measured(_ reading: WindowMetrics.Reading) {
        if firstFit == .landed, reading.box != measuredReading?.box { firstFit = .over }
        if firstFit == .waiting, let last = measuredReading?.box, reading.box.width > last.width || reading.box.height > last.height { firstFit = .over }
        measuredReading = reading
        applyReading()
    }

    func hold(_ box: CGSize?) {
        heldBox = box
        fitHeld = true
        applyReading()
    }

    func noFitWillCome() {
        firstFit = .over
    }

    func cancelWork() {
        for task in [opening, loading, stepping, refreshing, walking, watching, holding, releasing, slowSigning] { task?.cancel() }
    }

    private func applyReading() {
        let base = measuredReading ?? seedReading
        var next = base
        if let heldBox, firstFit != .over || measuredReading.map({ $0.box.width <= heldBox.width && $0.box.height <= heldBox.height }) ?? true {
            next = WindowMetrics.Reading(box: heldBox, colorSpace: base?.colorSpace, dynamicRange: base?.dynamicRange ?? .standard)
        }
        guard let next, next != reading else { return }
        reading = next
        if !files.isEmpty { show() }
    }

    private func firstPictureFitted() {
        guard firstFit == .waiting, case .picture = content else { return }
        firstFit = fitHeld ? .landed : .over
        if firstFit == .over { applyReading() }
    }

    func choose() {
        let urls = Self.askForFiles(types: types)
        if urls.count > 1 { opensGroup?(urls) } else if let url = urls.first { open(url) }
    }

    static func askForFiles(types: [UTType]) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types + [.folder]
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }

    func next() {
        stepSignposts.begin()
        arrowStep {
            if page + 1 < pageCount {
                turnPage(to: page + 1, forward: true)
            } else if let counting, counting == loading, !counting.isCancelled {
                parked = counting
            } else {
                go(to: nextStop, forward: true)
            }
        }
    }

    var nextStop: Int { index + stepSize }

    func previous() {
        stepSignposts.begin()
        arrowStep {
            if page > 0 { turnPage(to: page - 1, forward: false) } else { go(to: index - stepSize, forward: false, lastPage: true) }
        }
    }

    func first() {
        if !editsText(#selector(NSResponder.moveToLeftEndOfLine(_:))) { go(to: 0, forward: true) }
    }

    func last() {
        if !editsText(#selector(NSResponder.moveToRightEndOfLine(_:))) { go(to: lastStop, forward: false) }
    }

    func next10() {
        if !editsText(#selector(NSResponder.moveWordRight(_:))) { jump(by: 10) }
    }

    func previous10() {
        if !editsText(#selector(NSResponder.moveWordLeft(_:))) { jump(by: -10) }
    }

    func jump(by count: Int) {
        guard !files.isEmpty else { return }
        let wrapped = ((index + count) % files.count + files.count) % files.count
        guard wrapped != index else { return }
        arrowStep { go(to: index + count, forward: count > 0) }
    }

    func editsText(_ selector: Selector) -> Bool {
        guard let window = chordWindow(), TextFocus.isEditing(window), let responder = window.firstResponder else { return false }
        NSApp.sendAction(selector, to: responder, from: nil)
        return true
    }

    func perform(_ action: Action, repeated: Bool = false, at time: TimeInterval = 0) -> Bool {
        let move: () -> Void
        switch action {
        case .next: move = { self.next() }
        case .previous: move = { self.previous() }
        case .first: move = { self.first() }
        case .last: move = { self.last() }
        case .next10: move = { self.next10() }
        case .previous10: move = { self.previous10() }
        case .next100: move = { self.jump(by: 100) }
        case .previous100: move = { self.jump(by: -100) }
        case .nextFolder, .previousFolder:
            if !repeated {
                if action == .nextFolder { nextFolder() } else { previousFolder() }
            }
            return true
        case .back, .forward:
            if !repeated { walk(ahead: action == .forward) }
            return true
        case .goToFolder:
            if !repeated { goToFolder() }
            return true
        case .open:
            if !repeated { choose() }
            return true
        case .sideBySide:
            if !repeated { toggleSideBySide() }
            return true
        case .rotateRight, .rotateLeft, .flipHorizontal:
            guard hasPicture else { return false }
            if !repeated {
                switch action {
                case .rotateRight: rotateRight()
                case .rotateLeft: rotateLeft()
                default: flip()
                }
            }
            return true
        default: return false
        }
        if repeated, time - lastMoveTime < ViewerOptions.stepInterval.read(defaults) { return true }
        lastMoveTime = time
        stepRepeats = repeated
        defer { stepRepeats = false }
        move()
        return true
    }

    func reload(forgetting urls: Set<URL> = []) {
        guard files.indices.contains(index) else { return }
        reloads += 1
        retitle()
        show(relearning: true, forgetting: urls.union([files[index]]).union(wantedPartner.map { [files[$0]] } ?? []))
    }

    private func openFolder(_ url: URL) async {
        let held = holdWatch(of: url)
        let pictures: [URL]
        let subfolders: Bool
        let used: FolderOrder
        do {
            (pictures, subfolders, used) = try await listTree(url)
        } catch {
            fail(.folder, url, error)
            resumeAfterFailedOpen()
            return
        }
        guard !Task.isCancelled else { return }
        if subfolders { remember(url) }
        loading?.cancel()
        unfinishedLoad = nil
        dropRefresh()
        folders.handOpened = nil
        if isUntitled { fileActions.untitled = nil }
        leaveArchive()
        folders.chosen = nil
        files = pictures
        index = 0
        page = 0
        pageCount = 1
        forward = true
        folder = url
        resetOrientation()
        if pictures.isEmpty {
            content = .emptyFolder(name: url.lastPathComponent)
        } else {
            history.record(pictures[0])
            show()
        }
        retitle()
        let restarted = held.subfolders != includesSubfolders
        watch(url, held: held)
        if listOrder(for: url) != used || subfolders != includesSubfolders || restarted { refresh(renamed: [:]) }
    }

    private func listTree(_ root: URL) async throws -> (pictures: [URL], subfolders: Bool, order: FolderOrder) {
        var subfolders = includesSubfolders
        var order = firstOrder(for: root)
        var pictures = try await lister.items(in: root, subfolders: subfolders, order: order)
        if subfolders != includesSubfolders {
            subfolders = includesSubfolders
            order = firstOrder(for: root)
            pictures = try await lister.items(in: root, subfolders: subfolders, order: order)
        }
        return (pictures, subfolders, order)
    }

    private func firstOrder(for root: URL) -> FolderOrder {
        var order = listOrder(for: root)
        if order.key == .dateCaptured { order.key = .name }
        return order
    }

    private func openFile(_ url: URL) async {
        let parent = root(of: url)
        let held = holdWatch(of: parent)
        async let listed = listTree(parent)
        let request = ImageRequest(url: url, fitting: reading?.box, colorSpace: reading?.colorSpace, dynamicRange: reading?.dynamicRange ?? .standard)
        guard !Task.isCancelled else { return }
        var decoded: DecodedImage?
        var size: Int64?
        var previewing = false
        if !lister.isVideo(url) {
            kept = [url]
            await cache.keep([request], for: windows.id)
            do {
                async let bytes = Self.fileSize(of: url)
                if Self.isRaw(url), let preview = try? await cache.preview(url), let thumbnail = preview.thumbnail {
                    decoded = DecodedImage(image: thumbnail, pixelSize: preview.pixelSize, pixelsPerPoint: preview.pixelsPerPoint, isComplete: false)
                    previewing = true
                } else {
                    decoded = try await cache.load(request)
                }
                size = await bytes
            } catch {
                if !Task.isCancelled, !files.isEmpty {
                    let window = keptWindow()
                    kept = Set(window.map(\.url))
                    await cache.keep(window, for: windows.id)
                }
                fail(.file, url, error)
                resumeAfterFailedOpen()
                return
            }
            guard !Task.isCancelled else { return }
        }
        unlanded = nil
        loading?.cancel()
        unfinishedLoad = nil
        dropRefresh()
        if isUntitled { fileActions.untitled = nil }
        leaveArchive()
        folders.chosen = nil
        files = [url]
        index = 0
        page = 0
        pageCount = 1
        folder = parent
        folders.handOpened = url
        let changes = listChanges
        let restarted = held.subfolders != includesSubfolders
        watch(parent, held: held)
        resetOrientation()
        if let decoded { showPicture(decoded, request: request, fileSize: size) } else { showVideo(url) }
        history.record(url)
        retitle()
        if previewing { show() }
        if Self.mayHavePages(url), let preview = try? await cache.preview(url), !Task.isCancelled, showsFile(url) {
            pageCount = preview.pageCount
            retitle()
        }
        let pictures: [URL]
        let subfolders: Bool
        let used: FolderOrder
        do {
            (pictures, subfolders, used) = try await listed
        } catch {
            if folder != nil { fail(.otherPictures, parent, error) }
            return
        }
        guard !Task.isCancelled, folder != nil else { return }
        if subfolders { remember(parent) }
        let placed = await Self.placed(url, in: pictures, order: used)
        guard !Task.isCancelled, folder != nil else { return }
        if placed.found { folders.handOpened = nil }
        forward = true
        guard listChanges == changes else {
            if files == [url] {
                files = placed.list
                index = placed.position
                retitle()
                refresh(renamed: [:])
            }
            return
        }
        dropRefresh()
        files = placed.list
        index = placed.position
        retitle()
        if listOrder(for: parent) != used || subfolders != includesSubfolders || restarted { refresh(renamed: [:]) }
        let window = keptWindow()
        guard window.first == request, !partnerOutOfStep() else { return show() }
        kept = Set(window.map(\.url))
        await cache.keep(window, for: windows.id)
    }

    func retitle(locale: Locale = .current) {
        for _ in 0..<4 {
            let next = wantedHeading(locale)
            guard next != heading else { return }
            heading = next
        }
    }

    private func wantedHeading(_ locale: Locale) -> Heading {
        var next = Heading()
        if let progress = fileActions.progressTitle {
            next.title = progress
        } else if files.indices.contains(index), let untitled = fileActions.untitled {
            next.title = untitled
            next.subtitle = pageCount > 1 ? PictureTitle.pageText(page + 1, of: pageCount, locale: locale) : ""
        } else if let picture = pictureTitle {
            next = Heading(title: picture.title(locale: locale), subtitle: picture.subtitle(locale: locale))
        } else if case .emptyFolder(let name) = content {
            next.title = name
        }
        return next
    }

    func fail(_ kind: Problem.Kind, _ url: URL, _ error: any Error) {
        guard !Task.isCancelled else { return }
        if case .loading = content { content = settled }
        problem = Problem(kind: kind, name: url.lastPathComponent, error: error as? MacLensError ?? .cannotOpen)
    }

    func resumeAfterFailedOpen() {
        guard !Task.isCancelled, files.indices.contains(index) else { return }
        if let opened = folders.handOpened, files == [opened] { refresh(renamed: [:]) }
        let cut = unfinishedLoad
        if cut == nil, case .picture(let decoded, let request) = content, decoded.isComplete, request.page == page, showsFile(request.url), pageCount > 1 || !Self.mayHavePages(request.url) { return }
        show(lastPage: cut?.lastPage ?? false, relearning: cut?.relearning ?? false)
    }

    static func mayHavePages(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .tiff) == true
    }

    static func isRaw(_ url: URL) -> Bool {
        if ["kdc", "mdc", "mef", "x3f"].contains(url.pathExtension.lowercased()) { return true }
        return UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true
    }

    private func turnPage(to target: Int, forward: Bool) {
        archives.session?.waiting = nil
        stepped()
        page = target
        resetOrientation()
        self.forward = forward
        retitle()
        show()
        settle()
    }

    func go(to target: Int, forward: Bool, lastPage: Bool = false, pressed: Bool = true) {
        guard !isCropping, !files.isEmpty else { return }
        let wrapped = (target % files.count + files.count) % files.count
        guard wrapped != index || pageCount > 1 else { return endWait() }
        guard !asksToLeave({ self.go(to: target, forward: forward, lastPage: lastPage, pressed: pressed) }) else { return }
        endDownload()
        guard !waits(for: target, at: wrapped, forward: forward, lastPage: lastPage) else { return }
        if pressed {
            presses += 1
            unlanded?.cancel()
            stepping?.cancel()
        }
        stepped()
        resetOrientation()
        if wrapped != index { pageCount = 1 }
        index = wrapped
        recordShown()
        page = lastPage ? pageCount - 1 : 0
        self.forward = forward
        retitle()
        show(lastPage: lastPage, step: true)
        settle()
    }

    private func stepped() {
        if resting.value { resting.send(false) }
    }

    private func arrowStep(_ move: () -> Void) {
        holdSideJobs()
        defer { keyHeld = false }
        move()
    }

    private func holdSideJobs() {
        let pause = stepPause ?? HeldKey.pause(defaults)
        holding?.cancel()
        holding = nil
        let paced = heldKey.repeats(at: stepClock(), within: pause)
        keyHeld = paced || stepRepeats
        guard keyHeld else { return }
        heldRun = true
        holding = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled, let self else { return }
            holding = nil
            endHeldRun()
            let stepping = !resting.value
            settle()
            guard stepping, resting.value else { return }
            await loading?.value
            guard resting.value, files.indices.contains(index) else { return }
            await cache.keep(keptWindow(), for: windows.id)
        }
    }

    func endHeldRun() {
        guard heldRun else { return }
        heldRun = false
        if let lastPage = quickRelease {
            quickRelease = nil
            releasing = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, files.indices.contains(index) else { return }
                releasing = nil
                show(lastPage: lastPage, step: true)
            }
            return
        }
        guard !showsStep, wantedPartner == nil, files.indices.contains(index), let load = loading else { return }
        armSlowSign()
        let url = files[index]
        if case .picture(_, let shown) = content, shown.url == url { return }
        guard !lister.isVideo(url), let request = keptWindow().first, request.url == url, request.page == 0, cache.keptImage(for: request) == nil else { return }
        Task { [weak self, cache] in
            let preview = try? await cache.preview(url)
            let size = await ViewerModel.fileSize(of: url)
            guard let self, loading == load, !load.isCancelled, !showsStep, keptWindow().first == request, preview?.pageCount == pageCount else { return }
            showStandIn(preview, for: request, fileSize: size)
        }
    }

    private func settle() {
        guard !resting.value, holding == nil, showsStep else { return }
        resting.send(true)
    }

    private var showsStep: Bool {
        switch content {
        case .loading: false
        case .picture(let shown, let request): shown.image !== standingIn && showsFile(request.url) && request.page == page
        case .video(let url): showsFile(url)
        case .empty, .cannotOpen, .emptyFolder: true
        }
    }

    func keptWindow() -> [ImageRequest] {
        let requests = PreloadWindow.requests(files, at: index, page: page, pageCount: pageCount, forward: forward, box: reading?.box, colorSpace: reading?.colorSpace, dynamicRange: reading?.dynamicRange ?? .standard, partner: wantedPartner, fullSize: resting.value, preloading: Int(ViewerOptions.preloadCount.read(defaults).rounded()))
            .prefix(keepsNeighbours ? .max : wantedPartner == nil ? 1 : 2)
            .filter { !lister.isVideo($0.url) }
        return archives.session?.readable(requests) ?? requests
    }

    func show(lastPage: Bool = false, relearning: Bool = false, forgetting: Set<URL> = [], step: Bool = false) {
        guard !holdsPage() else { return }
        endSlowSign()
        releasing?.cancel()
        releasing = nil
        quickRelease = nil
        let url = files[index]
        let first = keptWindow()
        let jump = !kept.contains(url)
        let single = step ? !stepRepeats : jump
        let learning = jump || (Self.mayHavePages(url) && (pageCount == 1 || relearning))
        let video = lister.isVideo(url)
        let ready = video || learning || !forgetting.isEmpty || wantedPartner != nil || windows.partner != nil || first.first?.url != url ? nil : cache.keptImage(for: first[0])
        if step, stepRepeats, heldRun, !video, wantedPartner == nil, windows.partner == nil, first.first?.url == url, ViewerOptions.showsQuickPreviews.read(defaults) {
            return showQuick(ready, for: first[0], lastPage: lastPage)
        }
        kept = Set(first.map(\.url))
        loading?.cancel()
        unfinishedLoad = (lastPage, relearning)
        if video { showVideo(url) }
        let pages = learning && Self.mayHavePages(url)
        loading = Task {
            defer { if !Task.isCancelled { unfinishedLoad = nil } }
            if !forgetting.isEmpty { await cache.forget(forgetting) }
            guard !Task.isCancelled else { return }
            var window = keptWindow()
            await cache.keep(window, for: windows.id)
            guard !video else { return }
            async let bytes = Self.fileSize(of: url)
            if let ready {
                let size = await bytes
                guard !Task.isCancelled, case .picture(let shown, let request) = content, shown.image === ready.image else { return }
                let facts = PictureFacts(url: request.url, page: request.page, fileSize: size)
                if windows.facts != facts { windows.facts = facts }
                return
            }
            guard let request = window.first else { return }
            let races = step && single && !pages && wantedPartner == nil
            let cache = cache
            async let early = pages && (lastPage || relearning) ? nil : cache.load(request)
            var preview: ImagePreview?
            if learning, !races { preview = try? await cache.preview(url) }
            if let preview {
                guard !Task.isCancelled else { return }
                if preview.pageCount != pageCount { pageCount = preview.pageCount }
                let learnedPage = max(0, lastPage ? pageCount - 1 : min(page, pageCount - 1))
                if learnedPage != page { page = learnedPage }
                retitle()
            }
            if pages, !Task.isCancelled {
                let turns = parked != nil && parked == counting
                counting = nil
                parked = nil
                if turns { return page + 1 < pageCount ? turnPage(to: page + 1, forward: true) : go(to: nextStop, forward: true) }
            }
            if preview != nil {
                let learned = keptWindow()
                guard !learned.isEmpty else { return }
                if learned != window { await cache.keep(learned, for: windows.id) }
                window = learned
            }
            let size = await bytes
            if single, !races, wantedPartner == nil { showStandIn(preview, for: window[0], fileSize: size) }
            let reads = races && !Task.isCancelled
            async let _ = reads ? showStandIn(try? await cache.preview(url), for: request, fileSize: size) : ()
            async let side = loadedPartner()
            do {
                let decoded = if window[0] == request, let sharp = try await early { sharp } else { try await cache.load(window[0]) }
                guard !Task.isCancelled else { return }
                let partner = await side
                guard !Task.isCancelled else { return }
                showPicture(decoded, request: window[0], fileSize: size, partner: partner)
                stepSignposts.shown(complete: decoded.isComplete)
                let rest = keptWindow()
                if rest != window { await cache.keep(rest, for: windows.id) }
            } catch {
                guard !Task.isCancelled else { return }
                content = .cannotOpen(name: url.lastPathComponent, error: error as? MacLensError ?? .cannotOpen)
            }
        }
        counting = pages && pageCount == 1 && !relearning ? loading : nil
        guard let ready else {
            if step, !heldRun { armSlowSign() }
            return
        }
        content = .picture(ready, request: first[0])
        stepSignposts.shown(complete: ready.isComplete)
    }

    private func armSlowSign() {
        slowSigning?.cancel()
        let delay = slowDelay
        slowSigning = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, case .picture(_, let request) = content, !(showsFile(request.url) && request.page == page), !windows.sideBySide else { return }
            slowSigning = nil
            slowStep = true
        }
    }

    private func endSlowSign() {
        slowSigning?.cancel()
        slowSigning = nil
        if slowStep { slowStep = false }
    }

    private func showQuick(_ ready: DecodedImage?, for request: ImageRequest, lastPage: Bool) {
        loading?.cancel()
        quickRelease = lastPage
        if let ready {
            content = .picture(ready, request: request)
            stepSignposts.shown(complete: ready.isComplete)
            return
        }
        let url = request.url
        loading = Task { [cache] in
            async let bytes = Self.fileSize(of: url)
            let preview = try? await cache.preview(url)
            let size = await bytes
            guard preview?.pageCount == pageCount else { return }
            showStandIn(preview, for: request, fileSize: size)
        }
    }

    private func showStandIn(_ preview: ImagePreview?, for request: ImageRequest, fileSize: Int64?) {
        guard !Task.isCancelled, request.page == 0, let preview, cache.keptImage(for: request) == nil else { return }
        guard let thumbnail = [preview.thumbnail, stripThumbnail(request.url)].compactMap({ $0 }).max(by: { max($0.width, $0.height) < max($1.width, $1.height) }) else { return }
        if case .picture(_, let shown) = content, shown == request { return }
        standingIn = thumbnail
        showPicture(DecodedImage(image: thumbnail, pixelSize: preview.pixelSize, pixelsPerPoint: preview.pixelsPerPoint, isComplete: false), request: request, fileSize: fileSize)
        stepSignposts.shown(complete: false)
    }
}

struct HeldKey {
    private var last: ContinuousClock.Instant?

    static func pause(_ defaults: UserDefaults?) -> Duration {
        let pace = defaults.map { ViewerOptions.stepInterval.read($0) } ?? ViewerOptions.stepInterval.fallback
        return .seconds(pace + NSEvent.keyRepeatInterval) + .milliseconds(100)
    }

    mutating func repeats(at now: ContinuousClock.Instant, within pause: Duration) -> Bool {
        defer { last = now }
        return last.map { $0.duration(to: now) < pause } ?? false
    }
}
