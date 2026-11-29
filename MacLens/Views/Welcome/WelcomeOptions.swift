import Foundation

nonisolated enum WelcomeOptions {
    static let shown = Option<Bool>("welcomeShown", false)
    static let page = Option<Int>("welcomePage", -1)

    @MainActor
    static func showsAtLaunch(_ defaults: UserDefaults) -> Bool {
        !shown.read(defaults) || WelcomePage(rawValue: page.read(defaults)) != nil
    }
}
