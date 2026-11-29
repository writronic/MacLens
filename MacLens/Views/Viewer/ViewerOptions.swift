import Foundation

nonisolated enum ViewerOptions {
    nonisolated enum Memory: String, Sendable, CaseIterable {
        case automatic, mb512, gb1, gb2, gb4

        var bytes: Int? {
            switch self {
            case .automatic: nil
            case .mb512: 512 << 20
            case .gb1: 1 << 30
            case .gb2: 2 << 30
            case .gb4: 4 << 30
            }
        }
    }

    nonisolated enum FileLimit: String, Sendable, CaseIterable {
        case mb50, mb100, mb200, mb500, gb1, gb2, noLimit

        var bytes: Int? {
            switch self {
            case .mb50: 50_000_000
            case .mb100: 100_000_000
            case .mb200: 200_000_000
            case .mb500: 500_000_000
            case .gb1: 1_000_000_000
            case .gb2: 2_000_000_000
            case .noLimit: nil
            }
        }
    }

    nonisolated enum SizeLimit: String, Sendable, CaseIterable {
        case px4000, px8000, px12000, px20000, px30000, px50000, noLimit

        var pixels: Int? {
            switch self {
            case .px4000: 4_000
            case .px8000: 8_000
            case .px12000: 12_000
            case .px20000: 20_000
            case .px30000: 30_000
            case .px50000: 50_000
            case .noLimit: nil
            }
        }
    }

    static let stepInterval = Option<Double>("stepInterval", 0.05, in: 0.05...0.95)
    static let showsQuickPreviews = Option<Bool>("showsQuickPreviewsWhileHeld", false)
    static let preloadCount = Option<Double>("preloadCount", Double(PreloadWindow.defaultCount), in: 0...30)
    static let cacheMemory = Option<Memory>("cacheMemory", .automatic)
    static let biggestFile = Option<FileLimit>("preloadBiggestFile", .noLimit)
    static let biggestSize = Option<SizeLimit>("preloadBiggestSize", .noLimit)
}
