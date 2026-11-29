import Foundation

nonisolated struct EngineCrashMarker {
    static let key = "videoEngineStarting"
    static let posterKey = "videoEnginePosterStarting"
    static let noticeKey = "videoEngineFellBack"
    static let thisRun = UUID().uuidString

    let defaults: UserDefaults
    var run = EngineCrashMarker.thisRun
    var slot = EngineCrashMarker.key

    var isLeftByAnEarlierRun: Bool {
        guard let found = defaults.string(forKey: slot) else { return false }
        return found != run
    }

    func set() {
        defaults.set(run, forKey: slot)
    }

    func clear() {
        defaults.removeObject(forKey: slot)
    }

    static func choseTheEngine(_ defaults: UserDefaults) -> Bool {
        defaults.string(forKey: VideoOptions.engine.key) == VideoEngineChoice.maclens.rawValue
    }

    static func clearPosterMarker(in defaults: UserDefaults) {
        EngineCrashMarker(defaults: defaults, slot: posterKey).clear()
    }

    static func isAnyLeftByAnEarlierRun(in defaults: UserDefaults, run: String = thisRun) -> Bool {
        markers(defaults, run).contains { $0.isLeftByAnEarlierRun }
    }

    static func checkAtLaunch(defaults: UserDefaults, run: String = thisRun) {
        guard isAnyLeftByAnEarlierRun(in: defaults, run: run) else { return }
        markers(defaults, run).forEach { $0.clear() }
        guard choseTheEngine(defaults) else { return }
        defaults.set(VideoEngineChoice.apple.rawValue, forKey: VideoOptions.engine.key)
        defaults.set(true, forKey: noticeKey)
    }

    private static func markers(_ defaults: UserDefaults, _ run: String) -> [EngineCrashMarker] {
        [key, posterKey].map { EngineCrashMarker(defaults: defaults, run: run, slot: $0) }
    }
}
