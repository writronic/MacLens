import AppKit
import Combine
import CoreGraphics
import Foundation
import MacLensInterface
import UniformTypeIdentifiers

@MainActor
final class EditModel: ObservableObject {
    static let saveQuality = 0.85
    static let offWhileCropping: Set<Action> = [
        .next, .previous, .first, .last, .next10, .previous10, .next100, .previous100, .nextFolder, .previousFolder, .back, .forward,
        .goToFolder, .goToItem, .randomItem, .rotateRight, .rotateLeft, .flipHorizontal, .flipVertical, .resetZoomAndRotation,
    ]
    static let scratch = FileManager.default.temporaryDirectory.appending(component: "com.writronic.maclens", directoryHint: .isDirectory)

    struct FileStamp: Equatable {
        let date: Date?
        let size: Int?
    }

    final class SavedStep {
        var saved: SavedPicture
        let edit: PictureEdit
        let orientation: Orientation
        var stamp: FileStamp?

        init(saved: SavedPicture, edit: PictureEdit, orientation: Orientation) {
            self.saved = saved
            self.edit = edit
            self.orientation = orientation
        }
    }

    private struct Landing {
        let url: URL
        let edit: PictureEdit
        let orientation: Orientation?
        var baked: Orientation?
    }

    private enum LeaveChoice {
        case save, cancel, dontSave
    }

    @Published private(set) var isEdited = false
    @Published private(set) var canSave = false
    @Published private(set) var canRevert = false
    @Published private(set) var copiesOnSave = false
    @Published private(set) var canSaveAs = false
    @Published private(set) var isCropping = false
    @Published var slideshowRuns = false {
        didSet { if slideshowRuns { cancelCrop() } }
    }
    @Published var contactSheetShows = false
    private(set) var crop: CropGeometry?
    private(set) var pending = PictureEdit() {
        didSet {
            if pending.adjustments != oldValue.adjustments { adjustmentsChanged.send(pending.adjustments) }
            if pending != oldValue { cancelCrop() }
        }
    }
    let adjustmentsChanged = PassthroughSubject<Adjustments, Never>()
    private(set) var working: Task<Void, Never>?
    private(set) var asking: Task<Void, Never>?
    private var leaving = false
    var windowClosed = false
    private var queued = 0
    private var waitingMove: (@MainActor () -> Void)?
    private var leaveMove: (move: @MainActor () -> Void, cancelled: @MainActor () -> Void)?
    private var dropsOn: Task<Void, Never>?
    private(set) var sizing: Task<Void, Never>? {
        willSet { objectWillChange.send() }
    }
    private(set) weak var window: NSWindow?
    let viewer: ViewerModel
    let editor: any PictureEditing
    let optimizer = OptimizeAction()
    var undoManager: @MainActor () -> UndoManager? = { nil }
    var ask: @MainActor (NSAlert) async -> NSApplication.ModalResponse = { _ in .cancel }
    var askSave: @MainActor (SaveRequest) async -> SaveChoice? = { _ in nil }
    var askSize: @MainActor (AdjustSizeModel) async -> AdjustSizeModel? = { _ in nil }
    var cropScroller: @MainActor () -> PictureScroller? = { nil }
    var fileStamp: @MainActor (URL) async -> FileStamp? = EditModel.stamp
    var fileBytes: @MainActor (URL) async -> Int? = EditModel.bytes
    var carryUndo: @MainActor (URL, Data?, Data?) -> Void = { _, _, _ in }
    lazy var closeGate = EditCloseGate(edit: self)
    lazy var renderer = EditRenderer(
        render: { [weak self] edit, kind in
            guard let self else { throw MacLensError.cannotEdit }
            return try await self.render(edit, kind)
        },
        show: { [weak self] image, edit, kind in self?.show(image, edit, kind) }
    )
    private var base: DecodedImage?
    private var detail: Task<DecodedImage, any Error>?
    private(set) var editedStamp: Task<FileStamp?, Never>?
    private var ownWrite = false
    private var landing: Landing? {
        didSet { refreshCanSave() }
    }
    private var formats: [PictureFormat]?
    private var saving = false
    private var copyPressed = false
    private var refusedInPlace = false
    private var sheets = 0
    private var shownFile: URL?
    private var seenFile: URL?
    private var seenOrientation = Orientation()
    private var seenUntitled = false
    private var seenArchive = false
    private var seenPicture = false
    private var adjustStart: PictureEdit?
    private var following: [AnyCancellable] = []
    private var cropPicture: (decoded: DecodedImage, request: ImageRequest)?
    private var cropOverlay: CropOverlay?
    private var copyingFrame: CGImage?
    private let savedSteps = NSHashTable<SavedStep>.weakObjects()

    init(viewer: ViewerModel, editor: any PictureEditing) {
        self.viewer = viewer
        self.editor = editor
        undoManager = { [weak self] in self?.window?.undoManager }
        ask = { [weak self] alert in
            guard let window = self?.window else { return alert.runModal() }
            return await withCheckedContinuation { done in alert.beginSheetModal(for: window) { done.resume(returning: $0) } }
        }
        askSave = { [weak self] request in await SaveFormatAccessory.present(request, on: self?.window) }
        askSize = { [weak self] model in await AdjustSizeSession.present(model, on: self?.window) }
        shownFile = viewer.current
        following = [
            viewer.$orientation.sink { [weak self] in
                self?.seenOrientation = $0
                if let crop = self?.crop, crop.orientation != $0 { self?.cancelCrop() }
                self?.refreshCanSave()
            },
            viewer.$content.sink { [weak self] in self?.follow(content: $0) },
            viewer.$index.map { [weak viewer] index in viewer.flatMap { ViewerModel.current(files: $0.files, index: index) } }.removeDuplicates().sink { [weak self] in
                self?.seenFile = $0
                self?.refreshCanSave()
            },
            viewer.$fileActions.map { $0.untitled != nil }.removeDuplicates().sink { [weak self] in
                self?.seenUntitled = $0
                self?.refreshCanSave()
            },
            viewer.$archives.map { $0.session != nil }.removeDuplicates().sink { [weak self] in
                self?.seenArchive = $0
                self?.refreshCanSave()
            },
            viewer.$lastFolderChange.sink { [weak self] in self?.follow(change: $0) },
            viewer.$heading.sink { [weak self] _ in self?.followShown() },
            viewer.$files.sink { [weak self] _ in self?.followFiles() },
        ]
    }

    func join() {
        viewer.edit.asksLeave = { [weak self] move in self?.asksToLeave(move) ?? false }
        viewer.edit.asksLeaveReplacing = { [weak self] move in self?.asksToLeave(move, replacing: true) ?? false }
        viewer.edit.asksLeaveClosing = { [weak self] move in self?.asksToLeave(move, closing: true) ?? false }
        viewer.edit.turnsUnsaved = { [weak self] in self?.turnedUnsaved ?? false }
        viewer.edit.asksLeaveWithCancel = { [weak self] move, cancelled in
            guard let self, sheets == 0 else { return false }
            return asksToLeave(move, cancelled: cancelled)
        }
        viewer.edit.fullDetailRender = { [weak self] in
            guard let self else { throw MacLensError.cannotEdit }
            return try await self.fullDetailRender()
        }
        viewer.edit.writing = { [weak self] in self?.working }
    }

    func attach(_ window: NSWindow) {
        self.window = window
        windowClosed = false
        window.isDocumentEdited = isEdited
        if window.delegate !== closeGate {
            closeGate.original = window.delegate
            window.delegate = closeGate
        }
    }

    func update(_ change: (inout PictureEdit) -> Void, actionName: String) {
        guard !saving, landing == nil else { return }
        var next = pending
        change(&next)
        next.quarterTurns = 0
        next.flipped = false
        if next != pending { step(to: next, actionName: actionName) }
    }

    var canEditPicture: Bool {
        canSaveAs && viewer.pageCount == 1 && !viewer.edit.animated && !contactSheetShows
    }

    var canAdjustSize: Bool {
        if case .picture(let decoded, _) = viewer.content, decoded.isVector { return false }
        return canEditPicture
    }

    var canStartAdjustSize: Bool { canAdjustSize && sizing == nil }

    var canExport: Bool { canSaveAs && sizing == nil && !contactSheetShows }

    func adjust(_ adjustments: Adjustments) {
        guard canEditPicture, adjustments != pending.adjustments, case .picture(let decoded, let request) = viewer.content else { return }
        if adjustStart == nil { adjustStart = pending }
        if !isEdited { begin(on: decoded, request: request) }
        pending.adjustments = adjustments
        mark(edited: true)
        renderer.askLive(pending)
    }

    func endAdjust(actionName: String) {
        guard let start = adjustStart else { return }
        adjustStart = nil
        if start != pending { register(self, title: actionName) { $0.step(to: start, actionName: actionName) } }
        if pending == PictureEdit() { apply(pending) } else { renderer.askFull(pending) }
    }

    func adjustSize() {
        guard canStartAdjustSize, case .picture(let decoded, let request) = viewer.content else { return }
        let turned = viewer.orientation.swapsSides
        sizing = Task { [self] in
            defer { sizing = nil }
            let bytes = await fileBytes(request.url)
            let sheet = AdjustSizeModel(source: decoded.pixelSize, crop: pending.crop?.size, size: pending.size, turned: turned, bytes: bytes)
            guard !Task.isCancelled, let chosen = await askSize(sheet), !Task.isCancelled, canAdjustSize else { return }
            update({ $0.size = chosen.stored }, actionName: String(localized: "Adjust Size", table: "Edit"))
        }
    }

    var canCrop: Bool {
        if isCropping { return true }
        guard canAdjustSize, !slideshowRuns, viewer.windows.partner == nil, case .picture(let decoded, _) = viewer.content else { return false }
        return decoded.isComplete
    }

    func toggleCrop() {
        if isCropping { applyCrop() } else { beginCrop() }
    }

    func beginCrop() {
        guard canCrop, !isCropping, case .picture(let decoded, let request) = viewer.content else { return }
        crop = CropGeometry(base: pending.crop ?? CGRect(origin: .zero, size: decoded.pixelSize), orientation: viewer.orientation)
        cropPicture = (decoded, request)
        setCropping(true)
        if let scroller = cropScroller() { cropOverlay = CropOverlay.attach(to: scroller, edit: self) }
    }

    func applyCrop() {
        guard let crop else { return }
        endCrop()
        guard !crop.isWhole else { return }
        update({ $0 = crop.applied(to: $0) }, actionName: String(localized: "Crop", table: "Edit"))
    }

    func cancelCrop() {
        if isCropping { endCrop() }
    }

    func changeCrop(_ change: (inout CropGeometry) -> Void) {
        guard var next = crop else { return }
        change(&next)
        guard next != crop else { return }
        crop = next
        cropOverlay?.refresh()
    }

    func perform(_ action: Action, repeated: Bool) -> Bool? {
        if action == .crop {
            if !repeated { toggleCrop() }
            return true
        }
        return isCropping && Self.offWhileCropping.contains(action) ? false : nil
    }

    func closeCrop() -> Bool {
        guard isCropping else { return false }
        endCrop()
        return true
    }

    private func endCrop() {
        crop = nil
        cropPicture = nil
        setCropping(false)
        let overlay = cropOverlay
        cropOverlay = nil
        overlay?.leave()
    }

    private func setCropping(_ cropping: Bool) {
        isCropping = cropping
        viewer.setCropping(cropping)
        refreshCanSave()
    }

    private func followCrop(_ content: ViewerModel.Content) {
        guard let held = cropPicture else { return }
        guard case .picture(let decoded, let request) = content, decoded.pixelSize == held.decoded.pixelSize,
              request != held.request || decoded.image === held.decoded.image else { return cancelCrop() }
        cropPicture = (decoded, request)
    }

    func revert() {
        guard canRevert, !isCropping, !saving, landing == nil, let url = viewer.current else { return }
        undoManager()?.removeAllActions(withTarget: self)
        viewer.fileActions.transforms.drop()
        guard isEdited else { return viewer.restore(Orientation()) }
        clearPending()
        land(url, edit: PictureEdit(), orientation: Orientation())
    }

    func save() {
        if canSave {
            _ = queue { [self] in await saveOrAsk(opening: true) }
        } else if copiesOnSave {
            saveAs()
        }
    }

    func saveAs() {
        if canSaveAs { pressCopy(opening: true) }
    }

    func export() {
        if canExport { pressCopy(opening: false) }
    }

    private func pressCopy(opening: Bool) {
        copyPressed = true
        refreshCanSave()
        _ = queue { [self] in
            copyPressed = false
            refreshCanSave()
            return await performCopy(opening: opening)
        }
    }

    func fullDetailRender() async throws -> CGImage {
        guard isEdited || isCropping else { throw MacLensError.cannotEdit }
        let edit = turnedEdit()
        let full = try await fullPicture()
        return try await editor.render(full.image, sourceSize: full.pixelSize, edit: edit)
    }

    private func fullPicture() async throws -> DecodedImage {
        if let detail { return try await detail.value }
        guard case .picture(_, let request) = viewer.content else { throw MacLensError.cannotEdit }
        return try await viewer.cache.load(ImageRequest(url: request.url, page: request.page))
    }

    func asksToLeave(_ move: @escaping @MainActor () -> Void, cancelled: @escaping @MainActor () -> Void = {}, replacing: Bool = false, closing: Bool = false) -> Bool {
        cancelCrop()
        guard !leaving else { return false }
        if waitingMove != nil {
            waitingMove = move
            return true
        }
        if let replaced = leaveMove {
            guard replacing else { return true }
            leaveMove = (move, cancelled)
            replaced.cancelled()
            return true
        }
        guard asks(closing) else { return false }
        guard sheets == 0 else { return true }
        sheets += 1
        leaveMove = (move, cancelled)
        asking = Task { [self] in
            let leaves: Bool
            let choice = await leaveChoice()
            switch choice {
            case .save:
                let inPlace = !viewer.isUntitled && !viewer.inArchive && viewer.current.flatMap(format) != nil
                leaves = await queue({ [self] in
                    guard asks(closing) else { return true }
                    if inPlace { return await saveOrAsk(opening: false) }
                    guard await performCopy(opening: false) else { return false }
                    discard()
                    return true
                }).value
            case .dontSave:
                leaves = true
            case .cancel:
                leaves = false
            }
            sheets -= 1
            let newest = leaveMove ?? (move, cancelled)
            leaveMove = nil
            guard leaves else { return newest.cancelled() }
            guard choice == .dontSave, queued > 0 else { return leave(through: newest.move, dropping: choice == .dontSave) }
            waitingMove = newest.move
            _ = queue { [self] in
                guard let move = waitingMove else { return }
                waitingMove = nil
                leave(through: move, dropping: asksAtQuit)
            }
        }
        return true
    }

    private func leave(through move: @MainActor () -> Void, dropping: Bool) {
        viewer.fileActions.onlyCopy = nil
        let open = viewer.opening
        leaving = true
        move()
        leaving = false
        guard dropping else { return }
        guard let opening = viewer.opening, opening != open else { return discard() }
        dropsOn = opening
        Task { [weak self] in
            await opening.value
            if self?.dropsOn == opening { self?.dropsOn = nil }
        }
    }

    var showsSheet: Bool { sheets > 0 || sizing != nil }

    var asksAtQuit: Bool { !leaving && !windowClosed && (isEdited || viewer.holdsOnlyCopy) }

    var turnedUnsaved: Bool {
        !leaving && !windowClosed && !saving && landing == nil && seenPicture && !seenArchive && seenOrientation != Orientation()
    }

    var asksAtClose: Bool { asksAtQuit || turnedUnsaved }

    private func asks(_ closing: Bool) -> Bool { closing ? asksAtClose : asksAtQuit }

    func quitReply(_ answer: @escaping @MainActor (Bool) -> Void) -> NSApplication.TerminateReply {
        guard asksAtClose else { return .terminateNow }
        guard sheets == 0 else { return .terminateCancel }
        _ = asksToLeave({ answer(true) }, cancelled: { answer(false) }, closing: true)
        return .terminateLater
    }

    func format(of url: URL) -> PictureFormat? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        let wanted = type == .heif ? UTType.heic : type
        return writableFormats().first { format in UTType(format.rawValue).map { wanted.conforms(to: $0) } ?? false }
    }

    private func writableFormats() -> [PictureFormat] {
        if formats == nil { formats = editor.writableFormats() }
        return formats ?? []
    }

    func holdSaving(_ on: Bool) {
        saving = on
        refreshCanSave()
    }

    private func refreshCanSave() {
        let free = !saving && !copyPressed && landing == nil && seenPicture && !isCropping
        let changed = free && !seenArchive && (isEdited || seenOrientation != Orientation())
        let encodes = changed ? (seenUntitled ? false : seenFile.map { format(of: $0) != nil }) : nil
        let next = encodes == true
        let copies = encodes == false
        if next != canSave { canSave = next }
        let reverts = isEdited || seenOrientation != Orientation()
        if reverts != canRevert { canRevert = reverts }
        if copies != copiesOnSave { copiesOnSave = copies }
        if free != canSaveAs { canSaveAs = free }
    }

    private func follow(content: ViewerModel.Content) {
        followCrop(content)
        if case .picture = content { seenPicture = true } else { seenPicture = false }
        refreshCanSave()
        if let landing { return settle(landing, on: content) }
        if isEdited, let base, !base.isComplete, case .picture(let decoded, _) = content, decoded.isComplete {
            self.base = decoded
            renderer.ask(pending)
        }
    }

    private func follow(change: FolderChange?) {
        guard case .files(let renamed, _) = change else { return }
        if let file = shownFile { shownFile = FolderReconcile.moved(file, by: renamed) }
        for step in savedSteps.allObjects {
            let moved = FolderReconcile.moved(step.saved.url, by: renamed)
            if moved != step.saved.url { step.saved = SavedPicture(url: moved, backup: step.saved.backup) }
        }
    }

    private func followFiles() {
        guard dropsOn != nil else { return }
        dropsOn = nil
        discard()
    }

    private func followShown() {
        guard viewer.pendingRenamed.isEmpty, viewer.current?.standardizedFileURL.path != shownFile?.standardizedFileURL.path else { return }
        shownFile = viewer.current
        sizing?.cancel()
        discard()
    }

    private func discard() {
        cancelCrop()
        undoManager()?.removeAllActions(withTarget: self)
        guard isEdited else { return }
        clearPending()
        hideRender()
    }

    private func step(to next: PictureEdit, actionName: String) {
        guard !saving, landing == nil else {
            if undoManager()?.isUndoing == true { Task { _ = register(self, title: actionName) { $0.step(to: next, actionName: actionName) } } }
            return
        }
        guard case .picture(let decoded, let request) = viewer.content else { return }
        adjustStart = nil
        let previous = pending
        register(self, title: actionName) { $0.step(to: previous, actionName: actionName) }
        if !isEdited { begin(on: decoded, request: request) }
        apply(next)
    }

    private func begin(on decoded: DecodedImage, request: ImageRequest) {
        base = decoded
        editedStamp = stamped(request.url)
        let cache = viewer.cache
        let full = ImageRequest(url: request.url, page: request.page)
        detail = Task { try await cache.load(full) }
    }

    private func apply(_ next: PictureEdit) {
        pending = next
        guard next != PictureEdit() else {
            clearPending()
            return hideRender()
        }
        mark(edited: true)
        renderer.ask(next)
    }

    private func clearPending() {
        renderer.stop()
        adjustStart = nil
        pending = PictureEdit()
        base = nil
        detail?.cancel()
        detail = nil
        editedStamp = nil
        mark(edited: false)
    }

    private func mark(edited: Bool) {
        guard edited != isEdited else { return }
        isEdited = edited
        viewer.setEdited(edited ? String(localized: "Edited", table: "Edit") : nil)
        window?.isDocumentEdited = edited
        refreshCanSave()
    }

    private func hideRender() {
        if viewer.edit.render != nil { viewer.edit.render = nil }
        if viewer.edit.renderDetail != nil { viewer.edit.renderDetail = nil }
    }

    private func render(_ edit: PictureEdit, _ kind: EditRenderer.Kind) async throws -> CGImage {
        switch kind {
        case .screen:
            guard let base else { throw MacLensError.cannotEdit }
            return try await editor.render(base.image, sourceSize: base.pixelSize, edit: edit)
        case .full:
            guard let detail else { throw MacLensError.cannotEdit }
            let full = try await detail.value
            return try await editor.render(full.image, sourceSize: full.pixelSize, edit: edit)
        }
    }

    private func show(_ image: CGImage, _ edit: PictureEdit, _ kind: EditRenderer.Kind) {
        switch kind {
        case .screen:
            guard let base else { return }
            viewer.edit.render = DecodedImage(image: image, pixelSize: edit.size ?? edit.crop?.size ?? base.pixelSize, pixelsPerPoint: base.pixelsPerPoint)
            viewer.edit.renderDetail = nil
        case .full:
            viewer.edit.renderDetail = image
        }
    }

    func turnedEdit() -> PictureEdit {
        var edit = crop?.applied(to: pending) ?? pending
        edit.quarterTurns = viewer.orientation.turns
        edit.flipped = viewer.orientation.flipped
        return edit
    }

    private func savedEdit(as target: PictureFormat, quality: Double, of shown: URL) -> PictureEdit {
        var edit = turnedEdit()
        let same = target == format(of: shown)
        edit.reencodes = same && SaveNaming.hasQuality(target) && quality != Self.saveQuality
        if !same { edit.onlyPage = viewer.page } else if viewer.pageCount > 1 { edit.editedPage = viewer.page }
        return edit
    }

    private func queue<T: Sendable>(_ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let previous = working
        queued += 1
        let task = Task {
            await previous?.value
            defer { queued -= 1 }
            return await work()
        }
        working = Task { _ = await task.value }
        return task
    }

    private func saveOrAsk(opening: Bool) async -> Bool {
        refusedInPlace = false
        defer { refusedInPlace = false }
        if await performSave(asksOnRefusal: true) { return true }
        guard refusedInPlace, await performCopy(opening: opening) else { return false }
        if !opening { discard() }
        return true
    }

    private func performSave(quality: Double = EditModel.saveQuality, asksOnRefusal: Bool = false) async -> Bool {
        guard !saving, landing == nil, let url = viewer.current, !viewer.isUntitled, !viewer.inArchive, let format = format(of: url) else { return false }
        saving = true
        refreshCanSave()
        defer {
            saving = false
            refreshCanSave()
        }
        let before = pending
        let turned = viewer.orientation
        let edit = savedEdit(as: format, quality: quality, of: url)
        var source = PictureSource.file(url)
        if await changedOutside(url) {
            guard await question(Self.saveAnywayAlert()) == .alertFirstButtonReturn else { return false }
            guard let full = try? await detail?.value else {
                await showSaveFailure()
                return false
            }
            source = .image(full.image)
        }
        let saved: SavedPicture
        do {
            saved = try await carryingUndo(of: url) { try await editor.save(source, edit: edit, as: format, quality: quality, to: url) }
        } catch {
            if asksOnRefusal, format == .jpegXL, error as? MacLensError == .cannotSave {
                refusedInPlace = true
            } else {
                await showSaveFailure(error)
            }
            return false
        }
        noteOwnWrite(url)
        let saveStep = SavedStep(saved: saved, edit: before, orientation: turned)
        savedSteps.add(saveStep)
        register(saveStep, title: Self.saveTitle) { $0.undoSave(saveStep) }
        clearPending()
        land(url, edit: PictureEdit(), orientation: nil, baked: turned)
        saveStep.stamp = await fileStamp(url)
        return true
    }

    private func performCopy(opening: Bool) async -> Bool {
        copyingFrame = cropScroller()?.animationFrame
        defer { copyingFrame = nil }
        guard !saving, landing == nil, let shown = viewer.current, let choice = await choosePlace(for: shown) else { return false }
        if choice.url.standardizedFileURL.path == shown.standardizedFileURL.path {
            guard choice.format == format(of: shown), !viewer.isUntitled else {
                await showSaveFailure()
                return false
            }
            return await performSave(quality: choice.quality)
        }
        saving = true
        refreshCanSave()
        defer {
            saving = false
            refreshCanSave()
        }
        guard let source = await source(for: shown, as: choice.format) else {
            await showSaveFailure()
            return false
        }
        do {
            _ = try await editor.save(source, edit: savedEdit(as: choice.format, quality: choice.quality, of: shown), as: choice.format, quality: choice.quality, to: choice.url)
        } catch {
            await showSaveFailure(error)
            return false
        }
        await viewer.cache.forget([choice.url])
        guard opening else { return true }
        viewer.fileActions.onlyCopy = nil
        undoManager()?.removeAllActions(withTarget: self)
        clearPending()
        landing = Landing(url: choice.url, edit: PictureEdit(), orientation: Orientation())
        viewer.adopt(choice.url)
        return true
    }

    private func choosePlace(for shown: URL) async -> SaveChoice? {
        let formats = writableFormats()
        let fallback: PictureFormat? = formats.contains(.png) ? .png : formats.first
        guard let start = (refusedInPlace ? nil : format(of: shown)) ?? fallback else {
            await showSaveFailure()
            return nil
        }
        saving = true
        sheets += 1
        refreshCanSave()
        defer {
            saving = false
            sheets -= 1
            refreshCanSave()
        }
        let untitled = viewer.isUntitled
        return await askSave(SaveRequest(
            folder: untitled ? nil : (viewer.archiveURL ?? shown).deletingLastPathComponent(),
            name: untitled ? SaveNaming.untitled(at: .now, format: start) : SaveNaming.name(shown.lastPathComponent, as: start),
            formats: formats,
            format: start,
            quality: Self.saveQuality,
            estimate: { [self] format, quality in await estimate(format, quality) }
        ))
    }

    private func source(for url: URL, as target: PictureFormat) async -> PictureSource? {
        if let copyingFrame, target != format(of: url) { return .image(copyingFrame) }
        guard await changedOutside(url) else { return .file(url) }
        guard let full = try? await detail?.value else { return nil }
        return .image(full.image)
    }

    private func changedOutside(_ url: URL) async -> Bool {
        guard isEdited, !ownWrite else { return false }
        let baseline = editedStamp
        let now = await fileStamp(url)
        return await baseline?.value != now
    }

    private func stamped(_ url: URL) -> Task<FileStamp?, Never> {
        Task { [fileStamp] in await fileStamp(url) }
    }

    static func carryingStamp(of url: URL, among edits: [EditModel], across write: () async throws -> Void) async rethrows {
        let path = url.standardizedFileURL.path
        var carried: [(edit: EditModel, before: FileStamp?)] = []
        var steps: [(SavedStep, EditModel)] = []
        for edit in edits {
            let before = await edit.fileStamp(url)
            steps += edit.savedSteps.allObjects.filter { $0.saved.url.standardizedFileURL.path == path && $0.stamp == before }.map { ($0, edit) }
            let owns = await edit.editedStamp?.value == before
            guard edit.viewer.current?.standardizedFileURL.path == path, !edit.isEdited || owns else { continue }
            carried.append((edit, before))
        }
        for window in carried { window.edit.ownWrite = true }
        defer { for window in carried { window.edit.ownWrite = false } }
        try await write()
        for window in carried { window.edit.noteOwnWrite(url) }
        for (edit, before) in carried {
            if let baseline = edit.editedStamp, await baseline.value == before, edit.editedStamp == baseline { edit.editedStamp = edit.stamped(url) }
        }
        for (step, edit) in steps { step.stamp = await edit.fileStamp(url) }
    }

    private func estimate(_ format: PictureFormat, _ quality: Double) async -> Int? {
        guard let shown = viewer.current, let source = await source(for: shown, as: format) else { return nil }
        try? FileManager.default.createDirectory(at: Self.scratch, withIntermediateDirectories: true)
        let file = Self.scratch.appending(component: "\(UUID().uuidString).\(SaveNaming.fileExtension(of: format))")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? await editor.save(source, edit: savedEdit(as: format, quality: quality, of: shown), as: format, quality: quality, to: file)) != nil else { return nil }
        return try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int
    }

    private func undoSave(_ saveStep: SavedStep) {
        let undo = register(saveStep, title: Self.saveTitle) { $0.redoSave(saveStep) }
        swapBack(saveStep, undo) { [self] url in land(url, edit: saveStep.edit, orientation: saveStep.orientation) }
    }

    private func redoSave(_ saveStep: SavedStep) {
        let undo = register(saveStep, title: Self.saveTitle) { $0.undoSave(saveStep) }
        swapBack(saveStep, undo) { [self] url in
            clearPending()
            land(url, edit: PictureEdit(), orientation: Orientation())
        }
    }

    private func swapBack(_ saveStep: SavedStep, _ undo: UndoManager?, whenShown: @escaping @MainActor (URL) -> Void) {
        _ = queue { [self] in
            let url = saveStep.saved.url
            if let baseline = saveStep.stamp, let now = await fileStamp(url), now != baseline, await question(Self.saveAnywayAlert()) != .alertFirstButtonReturn {
                undo?.removeAllActions(withTarget: saveStep)
                return false
            }
            do {
                try await carryingUndo(of: url) { try await editor.swapBack(saveStep.saved) }
            } catch {
                undo?.removeAllActions(withTarget: saveStep)
                await showSaveFailure(error)
                return false
            }
            noteOwnWrite(url)
            if viewer.current?.standardizedFileURL.path == url.standardizedFileURL.path {
                whenShown(url)
            } else {
                viewer.reload(forgetting: [url])
            }
            saveStep.stamp = await fileStamp(url)
            return true
        }
    }

    private func land(_ url: URL, edit: PictureEdit, orientation: Orientation?, baked: Orientation? = nil) {
        landing = Landing(url: url, edit: edit, orientation: orientation, baked: baked)
        viewer.reload(forgetting: [url])
    }

    private func settle(_ landing: Landing, on content: ViewerModel.Content) {
        switch content {
        case .empty, .loading:
            return
        case .picture(let decoded, let request):
            let same = request.url.standardizedFileURL.path == landing.url.standardizedFileURL.path
            guard decoded.isComplete || !same else { return }
            self.landing = nil
            hideRender()
            guard same else { return }
            restoreTurn(of: landing)
            if landing.edit != PictureEdit() {
                begin(on: decoded, request: request)
                apply(landing.edit)
            }
        case .cannotOpen, .emptyFolder, .video:
            self.landing = nil
            hideRender()
            restoreTurn(of: landing)
        }
    }

    private func restoreTurn(of landing: Landing) {
        if let baked = landing.baked {
            viewer.restore(Self.turn(viewer.orientation, after: baked))
        } else if let orientation = landing.orientation {
            viewer.restore(orientation)
        }
    }

    private static func turn(_ shown: Orientation, after baked: Orientation) -> Orientation {
        guard baked.flipped else { return Orientation(turns: shown.turns - baked.turns, flipped: shown.flipped) }
        return Orientation(turns: baked.turns - shown.turns, flipped: !shown.flipped)
    }

    func noteOwnWrite(_ url: URL) {
        viewer.noteOwnWrite(url)
    }

    func carryingUndo<T>(of url: URL, across write: () async throws -> T) async rethrows -> T {
        let before = await InspectorModel.identity(of: url)
        let result = try await write()
        let after = await InspectorModel.identity(of: url)
        carryUndo(url, before, after)
        return result
    }

    @discardableResult
    private func register(_ target: AnyObject, title: String, _ handler: @escaping @MainActor (EditModel) -> Void) -> UndoManager? {
        guard let undo = undoManager() else { return nil }
        undo.registerStep(target, title: title) { [weak self] in if let self { handler(self) } }
        return undo
    }

    private func question(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        sheets += 1
        defer { sheets -= 1 }
        return await ask(alert)
    }

    private func leaveChoice() async -> LeaveChoice {
        let keeps = viewer.holdsOnlyCopy
        let offersSave = keeps || !viewer.inArchive
        let choices: [LeaveChoice] = offersSave ? [.save, .cancel, .dontSave] : [.cancel, .dontSave]
        let alert = keeps ? Self.keepAlert(document: viewer.fileActions.untitled ?? viewer.title) : Self.leaveAlert(document: viewer.title, offersSave: offersSave)
        let reply = await question(alert)
        let chosen = reply.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return choices.indices.contains(chosen) ? choices[chosen] : .cancel
    }

    private func showSaveFailure(_ error: (any Error)? = nil) async {
        let alert = NSAlert()
        alert.messageText = String(localized: "The image couldn’t be saved.", table: "Edit")
        if error as? MacLensError == .diskFull { alert.informativeText = MacLensError.diskFull.reason(folder: false) }
        alert.addButton(withTitle: String(localized: "OK"))
        _ = await question(alert)
    }

    private static var saveTitle: String { String(localized: "Save", table: "Edit") }

    private static func leaveAlert(document: String, offersSave: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save the changes made to the document “\(document)”?", table: "Edit")
        alert.informativeText = String(localized: "Your changes will be lost if you don’t save them.", table: "Edit")
        if offersSave { alert.addButton(withTitle: saveTitle) }
        alert.addButton(withTitle: String(localized: "Cancel", table: "Edit")).keyEquivalent = "\u{1b}"
        let dontSave = alert.addButton(withTitle: String(localized: "Don’t Save", table: "Edit"))
        dontSave.keyEquivalent = "d"
        dontSave.keyEquivalentModifierMask = .command
        return alert
    }

    private static func keepAlert(document: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to keep this new document “\(document)”?", table: "Edit")
        alert.informativeText = String(localized: "You can choose to save your changes, or delete this document immediately. You can’t undo this action.", table: "Edit")
        alert.addButton(withTitle: String(localized: "Save…", table: "Edit"))
        alert.addButton(withTitle: String(localized: "Cancel", table: "Edit")).keyEquivalent = "\u{1b}"
        let delete = alert.addButton(withTitle: String(localized: "Delete", table: "Edit"))
        delete.hasDestructiveAction = true
        delete.keyEquivalent = "\u{8}"
        delete.keyEquivalentModifierMask = .command
        return alert
    }

    private static func saveAnywayAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "The changes made by the other application will be lost if you save. Save anyway?", table: "Edit")
        alert.addButton(withTitle: String(localized: "Save Anyway", table: "Edit"))
        alert.addButton(withTitle: String(localized: "Cancel", table: "Edit")).keyEquivalent = "\u{1b}"
        return alert
    }

    @concurrent private static func bytes(_ url: URL) async -> Int? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return try? fresh.resourceValues(forKeys: [.fileSizeKey]).fileSize
    }

    @concurrent private static func stamp(_ url: URL) async -> FileStamp? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        guard let values = try? fresh.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
        return FileStamp(date: values.contentModificationDate, size: values.fileSize)
    }
}
