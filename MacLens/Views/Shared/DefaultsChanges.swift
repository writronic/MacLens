import Combine
import Foundation

nonisolated extension UserDefaults {
    @MainActor
    func changes(_ follow: @escaping @MainActor @Sendable () -> Void) -> AnyCancellable {
        let others = OtherProcessChanges.watching(self)
        return NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: self)
            .map { @Sendable _ in others.sawInAppChange() }
            .merge(with: others.arrivals)
            .sink { @Sendable in
                if Thread.isMainThread {
                    MainActor.assumeIsolated(follow)
                } else {
                    Task { @MainActor in follow() }
                }
            }
    }
}

@MainActor
private final class OtherProcessChanges: NSObject {
    private static let shared = NSMapTable<UserDefaults, OtherProcessChanges>.weakToWeakObjects()

    let arrivals = PassthroughSubject<Void, Never>()
    nonisolated(unsafe) private let defaults: UserDefaults
    private let keys = SettingsFile.fields.map(\.key)
    private var observed = false
    private var inApp = false
    private var scheduled = false

    static func watching(_ defaults: UserDefaults) -> OtherProcessChanges {
        if let found = shared.object(forKey: defaults) { return found }
        let made = OtherProcessChanges(defaults)
        shared.setObject(made, forKey: defaults)
        return made
    }

    private init(_ defaults: UserDefaults) {
        self.defaults = defaults
        super.init()
        for key in keys { defaults.addObserver(self, forKeyPath: key, options: [], context: nil) }
    }

    deinit {
        for key in keys { defaults.removeObserver(self, forKeyPath: key) }
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated { arrived(inApp: false) }
    }

    nonisolated func sawInAppChange() {
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated { arrived(inApp: true) }
    }

    private func arrived(inApp fromApp: Bool) {
        if fromApp { inApp = true } else { observed = true }
        guard !scheduled else { return }
        scheduled = true
        Task { settle() }
    }

    private func settle() {
        let fromOtherProcess = observed && !inApp
        scheduled = false
        observed = false
        inApp = false
        if fromOtherProcess { arrivals.send() }
    }
}
