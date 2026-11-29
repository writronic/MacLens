import AppKit
import Foundation

enum Relaunch {
    struct QuitRefused: Error {}

    static let pendingKey = "resetPending"
    private static let dataKeys: Set<String> = ["recentFiles", "favoriteFolders", DefaultViewerModel.previousKey]
    static let waiterScript = "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open \"$1\""

    static func finishPendingReset(defaults: UserDefaults, domain: String) {
        guard defaults.bool(forKey: pendingKey) else { return }
        let data = (defaults.persistentDomain(forName: domain) ?? [:]).filter { dataKeys.contains($0.key) }
        defaults.removePersistentDomain(forName: domain)
        for (key, value) in data { defaults.set(value, forKey: key) }
    }

    static func reset(defaults: UserDefaults, domain: String, relaunch: @MainActor () throws -> Void) throws {
        let language = defaults.persistentDomain(forName: domain)?[AppLanguage.appleKey]
        defaults.set(true, forKey: pendingKey)
        defaults.removeObject(forKey: AppLanguage.appleKey)
        do {
            try relaunch()
        } catch {
            defaults.removeObject(forKey: pendingKey)
            defaults.set(language, forKey: AppLanguage.appleKey)
            throw error
        }
    }

    static func relaunch(
        run: (URL, [String]) throws -> Process = Relaunch.runDetached,
        terminate: () -> Void = { NSApp.terminate(nil) }
    ) throws {
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let waiter = try run(URL(filePath: "/bin/sh"), ["-c", waiterScript, pid, Bundle.main.bundlePath])
        terminate()
        waiter.terminate()
        throw QuitRefused()
    }

    static func failed(_ attempt: @MainActor () throws -> Void) -> Bool {
        do {
            try attempt()
            return false
        } catch is QuitRefused {
            return false
        } catch {
            return true
        }
    }

    nonisolated static func runDetached(_ executable: URL, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        try process.run()
        return process
    }
}
