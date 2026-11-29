import CoreGraphics
import Foundation
import SwiftUI

public struct AnimationTimeline: Sendable, Equatable {
    public let delays: [Duration]
    public let plays: Int?

    public init(delays: [Duration], plays: Int?) {
        self.delays = delays
        self.plays = plays
    }
}

public protocol AnimatedPicture: Sendable {
    var timeline: AnimationTimeline { get }
    func frame(at index: Int) async throws -> CGImage
}

public protocol AnimationReading: Sendable {
    func animation(at url: URL) async throws -> (any AnimatedPicture)?
}

public extension EnvironmentValues {
    @Entry var animationReader: any AnimationReading = MissingAnimationReader()
}

public enum MotionClipKind: Sendable, Equatable {
    case livePhoto
    case motionPhoto
}

public struct MotionClip: Sendable, Equatable {
    public let movie: URL
    public let kind: MotionClipKind

    public init(movie: URL, kind: MotionClipKind) {
        self.movie = movie
        self.kind = kind
    }
}

public protocol MotionPhotoFinding: Sendable {
    func clip(for picture: URL) async throws -> MotionClip?
    func discard(_ clip: MotionClip) async
}

public extension EnvironmentValues {
    @Entry var motionPhotoFinder: any MotionPhotoFinding = MissingMotionPhotoFinder()
}
