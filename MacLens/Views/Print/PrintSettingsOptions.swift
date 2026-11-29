import CoreGraphics
import Foundation

nonisolated enum PrintSettingsOptions {
    static let remembered = Option<Data>("printRemembered", Data())
    static let showsPrintPanel = Option<Bool>("showsPrintPanel", true)
}

nonisolated struct PrintChoices: Codable, Equatable, Sendable {
    enum Scale: String, Codable, Sendable {
        case printEntireImage, fillEntirePaper, stretchToFillPage, actualSize
    }

    static let margins = 0.0...100.0

    var printer: String?
    var paper: String?
    var landscape = false
    var autoRotate = true
    var scale = Scale.printEntireImage
    var blackAndWhite = false
    var top = 10.0
    var bottom = 10.0
    var left = 10.0
    var right = 10.0

    static func stored(in defaults: UserDefaults) -> PrintChoices {
        (try? JSONDecoder().decode(PrintChoices.self, from: PrintSettingsOptions.remembered.read(defaults))) ?? PrintChoices()
    }

    func store(in defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: PrintSettingsOptions.remembered.key)
    }

    func isLandscape(for picture: CGSize) -> Bool {
        autoRotate ? picture.width > picture.height : landscape
    }

    func printable(on paper: CGSize) -> CGRect {
        PrintLayout.printable(on: paper, top: top, bottom: bottom, left: left, right: right)
    }
}
