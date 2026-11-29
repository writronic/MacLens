import AppKit
import Combine
import Foundation
import MacLensInterface
import MapKit

nonisolated struct InspectorRow: Equatable, Identifiable, Sendable {
    let label: String
    let value: String
    var fileDate: DateEdit.FileDate?
    var control: FileControl?

    nonisolated enum FileControl: Sendable {
        case name
        case place
    }

    var id: String { label }

    var title: String { InspectorFormat.label(label) }
}

private final class UndoEntry {
    let url: URL
    weak var undo: UndoManager?
    var identity: Data?

    init(url: URL, undo: UndoManager) {
        self.url = url
        self.undo = undo
    }
}

struct WriteOrigin {
    weak var viewer: ViewerModel?
    weak var window: NSWindow?
    weak var undo: UndoManager?
}

struct DateSlot: Hashable {
    let url: URL
    let title: String
}

private struct DateBurst {
    var newest: MetadataChange?
    var before: MetadataChange
    var writes = 0
}

@MainActor
final class InspectorModel: ObservableObject {
    nonisolated struct Stamp: Equatable, Sendable {
        let size: Int
        let modified: Date
        let changed: Date
    }

    enum Content: Equatable {
        case none
        case loading(URL)
        case facts(URL, PictureInfo)
        case failed(URL, String)

        var url: URL? {
            switch self {
            case .none: nil
            case .loading(let url), .facts(let url, _), .failed(let url, _): url
            }
        }

        var isFailed: Bool {
            if case .failed = self { true } else { false }
        }

        func moved(to url: URL) -> Content {
            switch self {
            case .none: .none
            case .loading: .loading(url)
            case .facts(_, let info): .facts(url, info)
            case .failed(_, let reason): .failed(url, reason)
            }
        }
    }

    @Published private(set) var content = Content.none {
        didSet {
            switch content {
            case .facts(_, let info):
                camera = CameraValues.rows(for: info, locale: locale)
                kept = nil
            case .none:
                camera = []
                kept = nil
            case .loading, .failed:
                camera = []
                if case .facts = oldValue { kept = frozen(oldValue) }
            }
        }
    }
    private(set) var camera: [CameraRow] = []
    private(set) var kept: InspectorModel?
    private(set) var reading: Task<Void, Never>?
    private(set) var writing: Task<Void, Never>?
    let commitsTyping = PassthroughSubject<Void, Never>()
    private var queued = 0
    private var refused = false
    private var pendingRatings: [URL: Int] = [:]
    private var pendingTags: [URL: [FinderTag]] = [:]
    private var bursts: [DateSlot: DateBurst] = [:]
    private let undoEntries = NSHashTable<UndoEntry>.weakObjects()
    var undoManager: () -> UndoManager? = { nil }
    var beep: () -> Void = { NSSound.beep() }
    var present: @MainActor (NSAlert, NSWindow?) async -> Void = { alert, window in
        if let window {
            _ = await alert.beginSheetModal(for: window)
        } else {
            _ = alert.runModal()
        }
    }
    var confirm: @MainActor (NSAlert, NSWindow?) async -> Bool = { alert, window in
        let response = if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        return response == .alertFirstButtonReturn
    }
    var refusesWrites: @MainActor (URL) async -> Bool = InspectorModel.refuses
    var openInMaps: (MKMapItem) -> Void = { _ = $0.openInMaps(launchOptions: nil) }
    var makeMap: @MainActor () -> MKMapView = { LocationMap.live() }
    private(set) lazy var locationMap = LocationMap(make: makeMap)
    private(set) var presenting: Task<Void, Never>?
    private var questions = 0
    private(set) weak var followed: ViewerModel?
    weak var actions: FileActionsModel? {
        willSet { objectWillChange.send() }
    }
    private let edits = NSHashTable<EditModel>.weakObjects()
    weak var edit: EditModel? {
        willSet { objectWillChange.send() }
        didSet {
            guard let edit else { return }
            edits.add(edit)
            edit.carryUndo = { [weak self] url, before, after in self?.carryUndo(of: url, from: before, to: after) }
        }
    }
    var asking: Bool { questions > 0 }
    private(set) var renaming = false
    private(set) var moving: Task<Void, Never>?
    weak var followedWindow: NSWindow?
    private var editor: (any MetadataEditing)?
    private var requested: URL?
    private var stamped: (url: URL, file: Stamp)?
    private var following: AnyCancellable?
    private var followingAttributes: AnyCancellable?
    private var followingReloads: AnyCancellable?
    private let settle: Duration?
    private let pasteboard: NSPasteboard
    let locale: Locale

    var shown = true {
        didSet { if shown, !oldValue { refresh() } }
    }

    init(settle: Duration? = nil, pasteboard: NSPasteboard = .general, locale: Locale = .autoupdatingCurrent) {
        self.settle = settle
        self.pasteboard = pasteboard
        self.locale = locale
    }

    var rows: [InspectorRow] {
        guard case .facts(let url, let info) = content else { return [] }
        return GeneralSection.rows(url: url, info: info, locale: locale, place: followed?.showsPage(url) == true ? followed?.archiveURL : nil)
    }

    var shownEdit: EditModel? {
        guard let edit, edit.viewer === followed else { return nil }
        return edit
    }

    var rating: Int {
        if case .facts(_, let info) = content { max(0, info.rating) } else { 0 }
    }

    var canRate: Bool {
        switch content {
        case .none: false
        case .facts: canWrite(.xmp)
        case .loading(let url), .failed(let url, _): !isUntitled(url)
        }
    }

    private func frozen(_ facts: Content) -> InspectorModel {
        let copy = InspectorModel(pasteboard: pasteboard, locale: locale)
        copy.followed = followed
        copy.locationMap = locationMap
        copy.content = facts
        return copy
    }

    func canWrite(_ need: MetadataWrites) -> Bool {
        guard editor != nil, case .facts(let url, let info) = content, !isUntitled(url) else { return false }
        return info.writes.contains(need)
    }

    private func isUntitled(_ url: URL, via viewer: ViewerModel? = nil) -> Bool {
        guard let viewer = viewer ?? followed else { return false }
        return viewer.showsUntitled(url) || viewer.showsPage(url)
    }

    func use(_ editor: any MetadataEditing) {
        let first = self.editor == nil
        self.editor = editor
        if first, let requested { show(requested) }
    }

    func follow(_ viewer: ViewerModel?) {
        followed = viewer
        guard let viewer else {
            followedWindow = nil
            actions = nil
            following = nil
            followingAttributes = nil
            followingReloads = nil
            return show(nil)
        }
        following = viewer.$index
            .map { [weak viewer] index in viewer.flatMap { ViewerModel.current(files: $0.files, index: index) } }
            .removeDuplicates()
            .sink { [weak self] in self?.show($0) }
        followingAttributes = viewer.$lastAttributeChange.dropFirst().sink { [weak self] in self?.attributesChanged($0) }
        followingReloads = viewer.$reloads.dropFirst().sink { [weak self] _ in self?.readAgain() }
    }

    private func attributesChanged(_ urls: Set<URL>) {
        guard let requested, urls.contains(where: { $0.standardizedFileURL == requested.standardizedFileURL }) else { return }
        readAgain()
    }

    private func readAgain() {
        if shown { refresh() }
    }

    func refresh() {
        guard queued == 0, let requested, let editor else { return }
        read(requested, with: editor, after: nil, unlessUnchanged: true)
    }

    func unfollow(_ viewer: ViewerModel) {
        if followed === viewer { follow(nil) }
    }

    func show(_ url: URL?) {
        reading?.cancel()
        requested = url
        guard let url else {
            content = .none
            return
        }
        let same = content.url == url || isRenamed(to: url)
        if !same {
            content = .loading(url)
        } else if let was = content.url, was != url {
            content = content.moved(to: url)
        }
        guard shown, let editor else { return }
        let held = settle ?? HeldKey.pause(followed?.defaults)
        let waits = followed?.keyHeld == true && !same
        read(url, with: editor, after: waits ? held : nil, unlessUnchanged: false)
    }

    private func read(_ url: URL, with editor: any MetadataEditing, after delay: Duration?, unlessUnchanged: Bool) {
        reading?.cancel()
        let refusesWrites = refusesWrites
        reading = Task { [weak self] in
            if let delay { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let stamp = await Self.stamp(of: url)
            guard !Task.isCancelled else { return }
            if unlessUnchanged, let self, self.holds(url, readAt: stamp) { return }
            let result: Content
            do {
                result = .facts(url, try await editor.info(for: url))
            } catch {
                result = .failed(url, ((error as? MacLensError) ?? .cannotReadInfo).reason(folder: false))
            }
            let refuses = await refusesWrites(url)
            guard !Task.isCancelled, let self, self.requested == url else { return }
            if self.queued > 0, case .facts = self.content { return }
            self.refused = refuses
            self.content = self.dated(result)
            if case .facts = result { self.stamped = stamp.map { (url, $0) } } else { self.stamped = nil }
        }
    }

    private func holds(_ url: URL, readAt stamp: Stamp?) -> Bool {
        guard let stamp, let stamped, stamped.url == url, stamped.file == stamp, case .facts(url, _) = content else { return false }
        return true
    }

    @concurrent private static func stamp(of url: URL) async -> Stamp? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .attributeModificationDateKey]
        guard let values = try? fresh.resourceValues(forKeys: keys),
            let size = values.fileSize, let modified = values.contentModificationDate, let changed = values.attributeModificationDate
        else { return nil }
        return Stamp(size: size, modified: modified, changed: changed)
    }

    private func dated(_ result: Content) -> Content {
        guard case .facts(let url, var info) = result, let page = followed?.archivePage(at: url) else { return result }
        info.created = nil
        info.accessed = nil
        info.modified = page.modified
        return .facts(url, info)
    }

    private func isRenamed(to url: URL) -> Bool {
        guard let was = content.url, case .files(let renamed, _)? = followed?.lastFolderChange else { return false }
        return FolderReconcile.moved(was.standardizedFileURL, by: renamed).standardizedFileURL == url.standardizedFileURL
    }

    var shownName: String { content.url?.lastPathComponent ?? "" }

    var fileOnDisk: URL? {
        guard actions != nil, case .facts(let url, _) = content, !isUntitled(url) else { return nil }
        return url
    }

    var canRenameOrMove: Bool { fileOnDisk != nil }

    func rename(to text: String, of file: URL) async {
        guard let actions, !renaming, !isUntitled(file), text != file.lastPathComponent else { return }
        renaming = true
        defer { renaming = false }
        _ = await actions.rename(file, to: text)
    }

    func move() {
        guard let actions, let file = fileOnDisk else { return }
        moving = Task { await actions.moveTo(file) }
    }

    func commit(_ text: String, of row: CameraRow, in url: URL) -> Bool {
        switch CameraValues.entry(text, for: row, locale: locale) {
        case .invalid:
            beep()
            return false
        case .clear:
            change(row, to: nil, in: url)
        case .set(let value):
            if value != row.value { change(row, to: value, in: url) }
        }
        return true
    }

    func choose(_ code: Int, for row: CameraRow, in url: URL) {
        if code != row.code { change(row, to: .code(code), in: url) }
    }

    func commit(_ text: String, field: MetadataText, shown: String, in url: URL) -> Bool {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard new != shown, !isUntitled(url) else { return false }
        if case .facts(url, let info) = content, !info.writes.contains(.xmp) { return false }
        apply(.text(field, new), undoing: .text(field, shown), to: url, undoTitle: field.undoTitle)
        return true
    }

    func setDate(_ picked: Date, of field: DateEdit.FileDate, shown: Date, in url: URL) {
        let date = DateEdit.keepingSeconds(of: shown, in: picked)
        if date != shown {
            sendDate(field.change(date), undoing: field.change(shown), to: url, undoTitle: field.undoTitle)
        }
    }

    func setDateCaptured(_ picked: Date, shown: DateComponents, in url: URL) {
        let components = DateEdit.components(of: picked, second: shown.second)
        if components != shown {
            sendDate(.dateTaken(components), undoing: .dateTaken(shown), to: url, undoTitle: String(localized: "Change Date Captured", table: "Inspector"))
        }
    }

    func addDateCaptured(_ picked: Date, in url: URL) {
        sendDate(.dateTaken(DateEdit.components(of: picked, second: nil)), undoing: .dateTaken(nil), to: url, undoTitle: String(localized: "Change Date Captured", table: "Inspector"))
    }

    private func sendDate(_ change: MetadataChange, undoing before: MetadataChange, to url: URL, undoTitle: String) {
        guard editor != nil, !isUntitled(url) else { return }
        let slot = DateSlot(url: url, title: undoTitle)
        var burst = bursts[slot] ?? DateBurst(before: before)
        let waiting = burst.newest != nil
        burst.newest = change
        if !waiting { burst.writes += 1 }
        bursts[slot] = burst
        if waiting {
            preview(change, of: url)
        } else {
            apply(change, undoing: before, to: url, undoTitle: undoTitle, slot: slot)
        }
    }

    @discardableResult
    func addTag(_ text: String, shown: [FinderTag], to url: URL) -> Bool {
        guard !isUntitled(url) else { return false }
        let current = pendingTags[url] ?? shown
        switch TagList.adding(text, to: current.map(\.name)) {
        case .nothing:
            return true
        case .invalid:
            beep()
            return false
        case .add(let names):
            changeTags(to: names, from: current, in: url)
            return true
        }
    }

    func removeTag(_ name: String, shown: [FinderTag], from url: URL) {
        guard !isUntitled(url) else { return }
        let current = pendingTags[url] ?? shown
        if let names = TagList.removing(name, from: current.map(\.name)) { changeTags(to: names, from: current, in: url) }
    }

    private func changeTags(to names: [String], from current: [FinderTag], in url: URL) {
        let labels = NSWorkspace.shared.fileLabels
        let tags = names.map { name in
            current.first { $0.name == name }
                ?? FinderTag(name: name, color: labels.firstIndex { $0.caseInsensitiveCompare(name) == .orderedSame } ?? 0)
        }
        apply(.tags(tags), undoing: .tags(current), to: url, undoTitle: String(localized: "Change Tags", table: "Inspector"))
    }

    func removeMetadata(for url: URL) {
        removeAfterAsking(NSAlert(removingMetadataFrom: url, keepingLocation: !canWrite(.removeLocation)), .removeAll, from: url)
    }

    func removeLocation(for url: URL) {
        removeAfterAsking(NSAlert(removingLocationFrom: url), .removeLocation, from: url)
    }

    private func removeAfterAsking(_ alert: NSAlert, _ change: MetadataChange, from url: URL) {
        guard !isUntitled(url) else { return }
        let origin = WriteOrigin(viewer: followed, window: followedWindow, undo: undoManager())
        let confirm = confirm
        questions += 1
        presenting = Task { [weak self] in
            let confirmed = await confirm(alert, origin.window)
            self?.questions -= 1
            guard confirmed else { return }
            self?.apply(change, undoing: nil, to: url, undoTitle: "", from: origin)
        }
    }

    @discardableResult
    func rate(_ stars: Int, of url: URL, from origin: WriteOrigin? = nil, announce: (@MainActor () -> Void)? = nil) -> Bool {
        if isUntitled(url, via: origin?.viewer) {
            beep()
            return false
        }
        var facts: PictureInfo?
        if case .facts(url, let info) = content { facts = info }
        let pending = pendingRatings[url]
        let known = pending ?? facts?.rating
        let sure = facts != nil && !refused
        if known == stars {
            if pending == nil || sure { announce?() }
            return true
        }
        if let facts, !facts.writes.contains(.xmp) {
            beep()
            return false
        }
        apply(
            .rating(stars), undoing: known.map { .rating(max(0, $0)) }, to: url,
            undoTitle: String(localized: "Set Rating", table: "Inspector"), from: origin, saved: sure ? nil : announce)
        if sure { announce?() }
        return true
    }

    func apply(_ change: MetadataChange, undoing inverse: MetadataChange?, to url: URL, undoTitle: String, from origin: WriteOrigin? = nil, slot: DateSlot? = nil, expecting expected: (@MainActor () -> Data?)? = nil, saved: (@MainActor () -> Void)? = nil) {
        guard let editor else { return }
        let origin = origin ?? WriteOrigin(viewer: followed, window: followedWindow, undo: undoManager())
        guard !isUntitled(url, via: origin.viewer) else { return }
        let factsKnown = if case .facts(url, _) = content { true } else { false }
        preview(change, of: url)
        if case .rating(let stars) = change { pendingRatings[url] = stars }
        if case .tags(let tags) = change { pendingTags[url] = tags }
        let replaying = origin.undo.map { $0.isUndoing || $0.isRedoing } ?? false
        let entry = replaying ? remember(inverse, undoing: change, in: url, titled: undoTitle, on: origin) : nil
        let earlier = writing
        let editing = edit?.viewer === origin.viewer ? edit : nil
        queued += 1
        writing = Task { [weak self, weak editing] in
            await earlier?.value
            await editing?.working?.value
            var change = change
            var inverse = inverse
            if let slot, let burst = self?.bursts[slot] {
                change = burst.newest ?? change
                inverse = burst.before
                self?.bursts[slot]?.newest = nil
            }
            var unchanged = false
            if inverse == nil, case .rating(let stars) = change {
                let current = (try? await editor.info(for: url))?.rating
                unchanged = current == stars
                inverse = current.map { .rating(max(0, $0)) }
            }
            var failure: MacLensError?
            let written = change
            let before = await Self.identity(of: url)
            var after = before
            do {
                if let identity = expected?(), before != identity {
                    failure = .fileNotFound
                } else if !unchanged {
                    try await EditModel.carryingStamp(of: url, among: self?.edits.allObjects ?? []) { try await editor.apply(written, to: url) }
                    after = await Self.identity(of: url)
                }
            } catch {
                failure = (error as? MacLensError) ?? .cannotChangeFile
            }
            guard let self else { return }
            queued -= 1
            if let slot {
                if failure == nil { bursts[slot]?.before = change }
                bursts[slot]?.writes -= 1
                if bursts[slot]?.writes == 0 { bursts[slot] = nil }
            }
            if failure != nil {
                if let entry { origin.undo?.removeAllActions(withTarget: entry) }
                if failure == .fileLocked || failure == .readOnlyVolume, content.url == url { refused = true }
            } else {
                if written == .removeAll {
                    for old in undoEntries.allObjects where old.url == url { old.undo?.removeAllActions(withTarget: old) }
                }
                if !unchanged {
                    origin.viewer?.noteOwnWrite(url)
                    carryUndo(of: url, from: before, to: after)
                    entry?.identity = after
                    if !replaying { remember(inverse, undoing: change, in: url, titled: undoTitle, on: origin)?.identity = after }
                }
                saved?()
            }
            if queued == 0 {
                pendingRatings = [:]
                pendingTags = [:]
                if let requested { await reread(requested, with: editor) }
            }
            if failure == .formatCannotStore, case .rating = written, !factsKnown {
                beep()
            } else if let failure {
                let alert = NSAlert(writeFailure: failure, file: url)
                let present = present
                presenting = Task { await present(alert, origin.window) }
            }
        }
    }

    private func change(_ row: CameraRow, to value: MetadataValue?, in url: URL) {
        apply(
            .camera(row.field, value), undoing: .camera(row.field, row.value), to: url,
            undoTitle: String(localized: "Change Camera Info", table: "Inspector"))
    }

    private func preview(_ change: MetadataChange, of url: URL) {
        guard case .facts(let shown, var info) = content, shown == url else { return }
        switch change {
        case .camera(let field, let value): info.camera[field] = value
        case .rating(let stars): info.rating = stars
        case .text(let field, let value): info.text[field] = value.isEmpty ? nil : value
        case .dateTaken(let date): info.dateTaken = date
        case .created(let date): info.created = date
        case .modified(let date): info.modified = date
        case .accessed(let date): info.accessed = date
        case .tags(let tags): info.tags = tags
        default: return
        }
        content = .facts(url, info)
    }

    private func carryUndo(of url: URL, from before: Data?, to after: Data?) {
        for old in undoEntries.allObjects where old.url == url && old.identity == before { old.identity = after }
    }

    @concurrent static func identity(of url: URL) async -> Data? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? Data
    }

    @concurrent private static func refuses(_ url: URL) async -> Bool {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try? fresh.resourceValues(forKeys: [.isUserImmutableKey, .volumeIsReadOnlyKey])
        return values?.isUserImmutable == true || values?.volumeIsReadOnly == true
    }

    private func reread(_ url: URL, with editor: any MetadataEditing) async {
        let stamp = await Self.stamp(of: url)
        guard let info = try? await editor.info(for: url), requested == url, queued == 0 else { return }
        content = dated(.facts(url, info))
        stamped = stamp.map { (url, $0) }
    }

    @discardableResult
    private func remember(_ inverse: MetadataChange?, undoing change: MetadataChange, in url: URL, titled title: String, on origin: WriteOrigin) -> UndoEntry? {
        guard let inverse, let undo = origin.undo else { return nil }
        let entry = UndoEntry(url: url, undo: undo)
        undoEntries.add(entry)
        let owns = undo.groupingLevel == 0 && !undo.isUndoing && !undo.isRedoing
        let byEvent = undo.groupsByEvent
        if owns {
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
        }
        undo.registerUndo(withTarget: entry) { [weak self] _ in
            withExtendedLifetime(entry) { self?.apply(inverse, undoing: change, to: url, undoTitle: title, from: origin, expecting: { entry.identity }) }
        }
        undo.setActionName(title)
        if owns {
            undo.endUndoGrouping()
            undo.groupsByEvent = byEvent
        }
        return entry
    }

    func copy(_ row: InspectorRow) { write(row.value) }

    func copyAll() { write(rows.map { "\($0.title) \($0.value)" }.joined(separator: "\n")) }

    private func write(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
