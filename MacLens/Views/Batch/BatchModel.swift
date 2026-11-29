import Combine
import CoreGraphics
import Foundation
import MacLensInterface

@MainActor
final class BatchModel: ObservableObject {
    enum State: Equatable {
        case idle, running, canceling, finished(cancelled: Bool)
    }

    struct Facts: Equatable, Sendable {
        let bytes: Int64?
        let pixels: CGSize?
    }

    struct LogLine: Identifiable, Equatable {
        enum Kind: Equatable {
            case wrote(old: Int64?, new: Int64?)
            case failed(cannotSave: Bool)
            case diskFull
            case backup
            case done
            case canceled
        }

        let id: Int
        let name: String
        let kind: Kind

        var oldSize: String? {
            guard case .wrote(let old, _) = kind else { return nil }
            return old.map { $0.formatted(.byteCount(style: .file)) }
        }

        var newSize: String? {
            guard case .wrote(_, let new) = kind else { return nil }
            return new.map { $0.formatted(.byteCount(style: .file)) }
        }
    }

    struct Panels {
        var files: @MainActor () -> [URL]
        var folders: @MainActor () -> [URL]
        var output: @MainActor () -> URL?
        var alert: @MainActor (_ folder: URL, _ error: MacLensError) -> Void
        var reveal: @MainActor (URL) -> Void
    }

    @Published private(set) var files: [URL] = [] {
        didSet {
            changed()
            refilter()
        }
    }

    @Published private(set) var outputFolder: URL? {
        didSet { changed() }
    }

    @Published var choices: BatchChoices {
        didSet {
            guard choices != oldValue else { return }
            choiceEdits += 1
            if let data = try? JSONEncoder().encode(choices) { defaults.set(data, forKey: BatchOptions.choices.key) }
            changed()
        }
    }

    @Published var filter = "" {
        didSet { refilter() }
    }

    @Published private(set) var state = State.idle
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var log: [LogLine] = []
    @Published private(set) var revision = 0
    @Published private(set) var thumbnailRefresh = 0
    let formats: [PictureFormat]
    private let resizer: any BatchResizing
    private let lister: any FolderListing
    private let loader: any ImageLoading
    private let defaults: UserDefaults
    private let panels: Panels
    private let now: @MainActor () -> Date
    private(set) var run: Task<Void, Never>?
    private(set) var visibleFiles: [URL] = []
    private var producing: BatchRun?
    private var generation = 0
    private var known: [URL: Facts] = [:]
    private var reading: [URL: Task<Facts, Never>] = [:]
    private var listEdits = 0
    private var outputEdits = 0
    private var choiceEdits = 0

    init(
        resizer: any BatchResizing, lister: any FolderListing, loader: any ImageLoading, formats: [PictureFormat],
        defaults: UserDefaults, panels: Panels, now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.resizer = resizer
        self.lister = lister
        self.loader = loader
        self.formats = formats
        self.defaults = defaults
        self.panels = panels
        self.now = now
        choices = BatchChoices.decoded(BatchOptions.choices.read(defaults))
    }

    var isRunning: Bool { state == .running || state == .canceling }

    var showsLog: Bool { state != .idle }

    var canceled: Bool { state == .finished(cancelled: true) }

    var canStart: Bool {
        !isRunning && !files.isEmpty && outputFolder != nil && choices.resize.isPositive
            && choices.thumbnails.allSatisfy { $0.hasSafeFolder && $0.resize.isPositive }
    }

    var thumbnailCount: Int {
        get { choices.thumbnails.count }
        set { choices.setThumbnailCount(newValue) { Self.thumbnailFolder(percent: $0) } }
    }

    nonisolated static func thumbnailFolder(percent: Int) -> String {
        String(localized: "Thumbnails \(percent)%", table: "Batch")
    }

    nonisolated static func backupName(at date: Date, locale: Locale) -> String {
        let stamp = date.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            locale: locale, timeZone: .current, calendar: Calendar(identifier: .gregorian)
        ))
        return String(localized: "MacLens Backup \(stamp)", table: "Batch")
    }

    func prefill(from picture: URL) async {
        guard !isRunning, state != .idle || files.isEmpty else { return }
        listEdits += 1
        let (mine, output, chosen) = (listEdits, outputEdits, choiceEdits)
        let folder = picture.deletingLastPathComponent()
        guard let pictures = await list(folder), mine == listEdits else { return }
        filter = ""
        files = pictures
        known = [:]
        reading = [:]
        revision += 1
        if output == outputEdits {
            outputFolder = folder.appending(path: String(localized: "Batch Resize", table: "Batch"), directoryHint: .isDirectory)
        }
        if let size = try? await loader.preview(picture).pixelSize, mine == listEdits, chosen == choiceEdits {
            choices.width = Int(size.width)
            choices.height = Int(size.height)
        }
    }

    func setThumbnail(_ index: Int, mode: BatchChoices.Mode? = nil, value: Double? = nil) {
        guard choices.thumbnails.indices.contains(index) else { return }
        let before = choices.thumbnails[index]
        let (mode, value) = (mode ?? before.mode, value ?? before.value)
        let after = before.with(mode: mode, value: value)
        choices.thumbnails[index] = after
        if after == before, mode != before.mode || value != before.value { thumbnailRefresh += 1 }
    }

    func addFiles() {
        add(panels.files())
    }

    func addFolders() async {
        for folder in panels.folders() { await addFolder(folder) }
    }

    func addFolder(_ folder: URL) async {
        if let pictures = await list(folder) { add(pictures) }
    }

    func add(_ urls: [URL]) {
        guard !isRunning else { return }
        var seen = Set(files.map { $0.resolvingSymlinksInPath().path })
        let fresh = urls.filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
        guard !fresh.isEmpty else { return }
        listEdits += 1
        files += fresh
    }

    func remove(_ url: URL) {
        guard !isRunning else { return }
        listEdits += 1
        files.removeAll { $0 == url }
    }

    func removeAll() {
        guard !isRunning, !files.isEmpty else { return }
        listEdits += 1
        files = []
    }

    func chooseOutput() {
        guard let folder = panels.output() else { return }
        outputEdits += 1
        outputFolder = folder
    }

    func start() {
        guard canStart, let outputFolder else { return }
        let format = choices.format.flatMap(PictureFormat.init(rawValue:)).flatMap { formats.contains($0) ? $0 : nil }
        let job = BatchJob(
            files: files, outputFolder: outputFolder, backupFolderName: Self.backupName(at: now(), locale: .current),
            resize: choices.resize, format: format,
            quality: choices.usesQuality ? Double(choices.quality) / 100 : nil, compression: choices.compression,
            thumbnails: choices.thumbnails
        )
        listEdits += 1
        generation += 1
        let mine = generation
        log = []
        completed = 0
        total = files.count
        state = .running
        let producing = resizer.run(job)
        self.producing = producing
        run = Task {
            for await event in producing.events where generation == mine && isRunning { handle(event) }
            if generation == mine, isRunning { finish(cancelled: state == .canceling) }
        }
    }

    func cancel() {
        guard state == .running else { return }
        producing?.cancel()
        state = .canceling
    }

    func showInFinder() {
        guard let outputFolder else { return }
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }
        var folder = outputFolder
        while !exists(folder), folder.path != "/" { folder.deleteLastPathComponent() }
        panels.reveal(folder)
    }

    func facts(for url: URL) async -> Facts {
        if let hit = known[url] { return hit }
        if let pending = reading[url] { return await pending.value }
        let loader = loader
        let task = Task { await Self.read(url, loader) }
        reading[url] = task
        let facts = await task.value
        if reading[url] == task {
            known[url] = facts
            reading[url] = nil
        }
        return facts
    }

    @concurrent
    private static func read(_ url: URL, _ loader: any ImageLoading) async -> Facts {
        var url = url
        url.removeAllCachedResourceValues()
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        let pixels = try? await loader.preview(url).pixelSize
        return Facts(bytes: bytes, pixels: pixels)
    }

    private func list(_ folder: URL) async -> [URL]? {
        do {
            return try await lister.pictures(in: folder, subfolders: false, order: FolderOrder())
        } catch {
            panels.alert(folder, (error as? MacLensError) ?? .cannotListFolder)
            return nil
        }
    }

    private func handle(_ event: BatchEvent) {
        switch event {
        case .wrote(let line):
            forgetFacts(of: [line.source, line.output].compactMap { $0 })
            let name = line.source.lastPathComponent
            if let failure = line.failure {
                append(name, failure == .diskFull ? .diskFull : .failed(cannotSave: failure == .cannotSave || failure == .cannotEdit))
            } else {
                append(name, .wrote(old: line.oldBytes, new: line.newBytes))
            }
            if line.thumbnailSet == nil { completed += 1 }
        case .backedUp(let folder): append(folder.lastPathComponent, .backup)
        case .finished(let cancelled): finish(cancelled: cancelled)
        }
    }

    private func refilter() {
        let needle = filter.trimmingCharacters(in: .whitespaces)
        visibleFiles = needle.isEmpty ? files : files.filter { $0.lastPathComponent.localizedCaseInsensitiveContains(needle) }
    }

    private func forgetFacts(of urls: [URL]) {
        for url in urls {
            known[url] = nil
            reading[url] = nil
        }
        revision += 1
    }

    private func finish(cancelled: Bool) {
        append("", cancelled ? .canceled : .done)
        state = .finished(cancelled: cancelled)
    }

    private func append(_ name: String, _ kind: LogLine.Kind) {
        log.append(LogLine(id: log.count, name: name, kind: kind))
    }

    private func changed() {
        guard case .finished = state else { return }
        state = .idle
        log = []
    }
}
