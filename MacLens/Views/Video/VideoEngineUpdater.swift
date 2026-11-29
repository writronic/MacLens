import Foundation
import MacLensInterface

final class VideoEngineUpdater {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let lastCheckKey = "videoEngineLastCheck"
    private static let day = 86_400
    private static let week = 604_800

    private let store: any VideoEngineStoring
    private let defaults: UserDefaults
    private let now: () -> Date
    private let sleep: Sleep

    init(
        store: any VideoEngineStoring,
        defaults: UserDefaults,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.store = store
        self.defaults = defaults
        self.now = now
        self.sleep = sleep
    }

    func run() async {
        do {
            try await sleep(.seconds(30))
            while true {
                await checkIfDue()
                try await sleep(.seconds(Self.day))
            }
        } catch {
            return
        }
    }

    func checkIfDue() async {
        guard VideoOptions.updatesAutomatically.read(defaults), await engineIsInstalled() else { return }
        let time = now()
        if let last = defaults.object(forKey: Self.lastCheckKey) as? Date, (0..<Double(Self.week)).contains(time.timeIntervalSince(last)) { return }
        defaults.set(time, forKey: Self.lastCheckKey)
        await store.checkForUpdate(installing: true)
    }

    private func engineIsInstalled() async -> Bool {
        for await state in store.states() { return VideoEngineRowModel.isInstalled(state) }
        return false
    }
}
