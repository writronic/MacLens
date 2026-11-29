import AVFoundation
import AVKit
import AppKit
import Combine
import SwiftUI

struct AppleVideoView: NSViewRepresentable {
    let player: AVPlayer
    let waitsForFrame: Bool

    final class Coordinator {
        var reveal: Set<AnyCancellable> = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = false
        view.allowsVideoFrameAnalysis = false
        view.player = player
        if waitsForFrame {
            view.alphaValue = 0
            view.publisher(for: \.isReadyForDisplay)
                .receive(on: RunLoop.main)
                .sink { [weak view] in if $0 { view?.alphaValue = 1 } }
                .store(in: &context.coordinator.reveal)
            player.publisher(for: \.timeControlStatus)
                .receive(on: RunLoop.main)
                .sink { [weak view] in if $0 == .playing { view?.alphaValue = 1 } }
                .store(in: &context.coordinator.reveal)
        }
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.reveal = []
        view.player = nil
    }
}
