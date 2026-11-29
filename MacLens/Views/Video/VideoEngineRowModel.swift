import Combine
import Foundation
import MacLensInterface

final class VideoEngineRowModel: ObservableObject {
    enum Control: Equatable {
        case download, reading, bar(Double?), installing, remove, update, restart, tryAgain
    }

    struct Line: Equatable {
        let text: String
        var isFailure = false
    }

    struct Row: Equatable {
        let control: Control
        let line: Line
        var radioEnabled = false
    }

    @Published private(set) var state = VideoEngineState.notInstalled
    @Published private(set) var isKnown = false
    @Published private(set) var isChecking = false
    @Published private(set) var isRetrying = false
    private(set) var bytes: Int64 = 0
    private var lastWasCheck = false
    private let store: any VideoEngineStoring
    private let defaults: UserDefaults
    let bundle: Bundle

    init(store: any VideoEngineStoring, defaults: UserDefaults, bundle: Bundle = .main) {
        self.store = store
        self.defaults = defaults
        self.bundle = bundle
    }

    var isInstalled: Bool { Self.isInstalled(state) }

    var choice: VideoEngineChoice {
        VideoOptions.engine.read(defaults) == .maclens && (isInstalled || !isKnown) ? .maclens : .apple
    }

    var updatesAutomatically: Bool {
        get { VideoOptions.updatesAutomatically.read(defaults) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: VideoOptions.updatesAutomatically.key)
        }
    }

    var row: Row {
        switch state {
        case .notInstalled:
            Row(control: .download, line: Line(text: description))
        case .readingManifest:
            Row(control: .reading, line: Line(text: description))
        case .downloading(let received, let total, let updating):
            Row(control: .bar(Self.fraction(received, total)), line: Line(text: progress(received, total)), radioEnabled: updating)
        case .installing(let updating):
            Row(control: .installing, line: Line(text: String(localized: "Installing…", table: "VideoEngine", bundle: bundle)), radioEnabled: updating)
        case .installed(let version, _, let update, let needsRestart, _):
            if let needsRestart {
                Row(control: .restart, line: Line(text: String(localized: "Restart MacLens to use version \(needsRestart).", table: "VideoEngine", bundle: bundle)), radioEnabled: true)
            } else if let update {
                Row(control: .update, line: Line(text: available(update)), radioEnabled: true)
            } else {
                installedRow(version)
            }
        case .damaged:
            Row(control: .download, line: Line(text: String(localized: "MacLens’s engine is damaged. Download it again.", table: "VideoEngine", bundle: bundle), isFailure: true))
        case .failed(let failure, let previous):
            if lastWasCheck, failure != .cannotLoad, let previous {
                installedRow(previous)
            } else {
                Row(control: .tryAgain, line: Line(text: words(for: failure), isFailure: true), radioEnabled: previous != nil)
            }
        }
    }

    var checkLine: Line? {
        guard !isChecking else { return nil }
        switch state {
        case .installed(_, _, let update, _, let upToDate):
            if let update { return Line(text: available(update)) }
            return upToDate ? Line(text: String(localized: "MacLens’s engine is up to date.", table: "VideoEngine", bundle: bundle)) : nil
        case .failed(let failure, _):
            return lastWasCheck && failure != .cannotLoad ? Line(text: words(for: failure), isFailure: true) : nil
        default:
            return nil
        }
    }

    func follow(received: () -> Void = {}) async {
        for await next in store.states() {
            apply(next)
            received()
        }
    }

    func choose(_ choice: VideoEngineChoice) {
        guard choice != self.choice, choice == .apple || isInstalled else { return }
        write(choice)
    }

    func download() async {
        lastWasCheck = false
        if !isInstalled { write(.apple) }
        await store.download()
    }

    func update() async {
        lastWasCheck = false
        await store.checkForUpdate(installing: true)
    }

    func check() async {
        lastWasCheck = true
        isChecking = true
        await store.checkForUpdate(installing: false)
        isChecking = false
    }

    func remove() async {
        lastWasCheck = false
        write(.apple)
        await store.remove()
    }

    func cancel() async {
        await store.cancel()
    }

    func tryAgain() async {
        guard !isRetrying else { return }
        isRetrying = true
        defer { isRetrying = false }
        if case .failed(.cannotRemove, _) = state {
            await remove()
        } else if case .failed(.cannotLoad, _) = state, isInstalled {
            await load()
        } else if isInstalled {
            await update()
        } else {
            await download()
        }
    }

    private func load() async {
        lastWasCheck = false
        if let player = try? await store.makePlayer() {
            await player.close()
        } else {
            await update()
        }
    }

    private func apply(_ next: VideoEngineState) {
        if case .installed(_, let bytes, _, _, _) = next { self.bytes = bytes }
        state = next
        isKnown = true
    }

    private func write(_ choice: VideoEngineChoice) {
        objectWillChange.send()
        defaults.set(choice.rawValue, forKey: VideoOptions.engine.key)
    }

    static func isInstalled(_ state: VideoEngineState) -> Bool {
        switch state {
        case .installed: true
        case .downloading(_, _, let updating), .installing(let updating): updating
        case .failed(_, let previous): previous != nil
        case .notInstalled, .readingManifest, .damaged: false
        }
    }

    static func restartPending(_ state: VideoEngineState?) -> Bool {
        guard case .installed(_, _, _, let needsRestart, _)? = state else { return false }
        return needsRestart != nil
    }

    static func cannotLoad(_ state: VideoEngineState) -> Bool {
        switch state {
        case .damaged, .failed(.cannotLoad, _): true
        default: false
        }
    }

    private var description: String {
        String(localized: "Plays every video format, including MKV, WebM, WMV, AVI and FLV. About 38 MB to download.", table: "VideoEngine", bundle: bundle)
    }

    private func installedRow(_ version: String) -> Row {
        Row(control: .remove, line: Line(text: String(localized: "Version \(version)", table: "VideoEngine", bundle: bundle)), radioEnabled: true)
    }

    private func available(_ version: String) -> String {
        String(localized: "Version \(version) is available.", table: "VideoEngine", bundle: bundle)
    }

    private static func fraction(_ received: Int64?, _ total: Int64?) -> Double? {
        guard let received, let total, total > 0 else { return nil }
        return min(Double(received) / Double(total), 1)
    }

    private func progress(_ received: Int64?, _ total: Int64?) -> String {
        guard let received, let total else { return description }
        let done = received.formatted(.byteCount(style: .file))
        let all = total.formatted(.byteCount(style: .file))
        return String(localized: "\(done) of \(all)", table: "VideoEngine", bundle: bundle)
    }

    private func words(for failure: VideoEngineFailure) -> String {
        switch failure {
        case .offline: String(localized: "MacLens can’t reach GitHub. Check your connection and try again.", table: "VideoEngine", bundle: bundle)
        case .notPublished: String(localized: "MacLens’s engine isn’t available yet. Try again later.", table: "VideoEngine", bundle: bundle)
        case .unreadableManifest: String(localized: "MacLens could not read the engine’s details. Try again later.", table: "VideoEngine", bundle: bundle)
        case .needsNewerMacOS: String(localized: "This engine needs a newer version of macOS.", table: "VideoEngine", bundle: bundle)
        case .interrupted: String(localized: "The download stopped. Try again.", table: "VideoEngine", bundle: bundle)
        case .diskFull: String(localized: "There isn’t enough space on this Mac.", table: "VideoEngine", bundle: bundle)
        case .damagedDownload: String(localized: "The download is damaged. Try again.", table: "VideoEngine", bundle: bundle)
        case .notVerified: String(localized: "MacLens could not verify the engine, so it was not installed.", table: "VideoEngine", bundle: bundle)
        case .cannotInstall: String(localized: "MacLens could not install the engine. Try again.", table: "VideoEngine", bundle: bundle)
        case .cannotLoad: String(localized: "MacLens’s engine could not load. Videos use Apple’s engine.", table: "VideoEngine", bundle: bundle)
        case .cannotRemove: String(localized: "MacLens could not remove the engine.", table: "VideoEngine", bundle: bundle)
        }
    }
}
