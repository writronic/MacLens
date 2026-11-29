import Foundation

nonisolated enum VideoEngineChoice: String, Sendable {
    case apple, maclens
}

nonisolated enum VideoOptions {
    static let engine = Option<VideoEngineChoice>("videoEngine", .apple)
    static let updatesAutomatically = Option<Bool>("videoEngineAutoUpdates", true)
}
