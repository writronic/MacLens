import AppKit
import Combine
import Foundation
import MacLensInterface
import SwiftUI

final class VideoBarModel: ObservableObject {
    typealias Sleep = @Sendable (Duration) async throws -> Void

    static let hideDelay = Duration.seconds(3)
    static let unknownClock = "--:--"

    @Published private(set) var isPlaying = false
    @Published private(set) var seconds = 0.0
    @Published private(set) var duration: Double?
    @Published private(set) var audio: [VideoTrack] = []
    @Published private(set) var subtitles: [VideoTrack] = []
    @Published private(set) var selectedAudio: Int?
    @Published private(set) var selectedSubtitle: Int?
    @Published private(set) var volume: Float = 1
    @Published private(set) var dragged: Double?
    @Published private(set) var shows = true
    @Published private(set) var isFullScreen = false
    var frame = CGRect.null
    private(set) var hiding: Task<Void, Never>?
    private var adjustingVolume = false
    private let player: any VideoEnginePlaying
    private let readsFullScreen: () -> Bool
    private let togglesFullScreen: () -> Void
    private let sleep: Sleep
    private var fullScreenWatch: AnyCancellable?

    init(
        player: any VideoEnginePlaying,
        isFullScreen: @escaping () -> Bool,
        toggleFullScreen: @escaping () -> Void,
        center: NotificationCenter = .default,
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
    ) {
        self.player = player
        readsFullScreen = isFullScreen
        togglesFullScreen = toggleFullScreen
        self.sleep = sleep
        fullScreenWatch = center.publisher(for: NSWindow.didEnterFullScreenNotification)
            .merge(with: center.publisher(for: NSWindow.didExitFullScreenNotification))
            .sink { [weak self] _ in self?.readFullScreen() }
    }

    var position: Double { dragged ?? seconds }

    var timeLineValue: Double { duration == nil ? 0 : position }

    var elapsedText: String { Self.clock(position) }

    var remainingText: String {
        guard let duration else { return Self.unknownClock }
        return "\u{2212}" + Self.clock(max(0, duration - position))
    }

    var times: AnyPublisher<String, Never> {
        $seconds.combineLatest($duration, $dragged)
            .map { seconds, duration, dragged in
                "\(Self.clock(dragged ?? seconds)) / \(duration.map { Self.clock($0) } ?? Self.unknownClock)"
            }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    func receive(_ event: VideoPlayerEvent) {
        switch event {
        case .time(let seconds, let duration):
            self.seconds = seconds
            if let duration { self.duration = duration }
        case .playing(let playing):
            if playing != isPlaying { setPlaying(playing) }
        case .tracks(let audio, let subtitles, let selectedAudio, let selectedSubtitle):
            self.audio = audio
            self.subtitles = subtitles
            self.selectedAudio = selectedAudio
            self.selectedSubtitle = selectedSubtitle
        case .firstFrame, .ended, .failed:
            break
        }
    }

    func play() {
        player.play()
        setPlaying(true)
    }

    func pause() {
        guard isPlaying else { return }
        player.pause()
        setPlaying(false)
    }

    func togglePlaying() {
        if isPlaying { pause() } else { play() }
    }

    func skip(by delta: Double) {
        let target = max(0, seconds + delta)
        seek(to: duration.map { min(target, $0) } ?? target)
    }

    func moveTimeLine(to value: Double) {
        if dragged == nil { seek(to: value) } else { dragged = value }
    }

    func editTimeLine(_ editing: Bool) {
        if editing {
            dragged = seconds
        } else if let dragged {
            self.dragged = nil
            seek(to: dragged)
            scheduleHide()
        }
    }

    func setVolume(_ value: Float) {
        volume = value
        player.setVolume(value)
    }

    func editVolume(_ editing: Bool) {
        adjustingVolume = editing
        scheduleHide()
    }

    func selectAudio(_ id: Int?) {
        selectedAudio = id
        player.selectAudio(id)
    }

    func selectSubtitle(_ id: Int?) {
        selectedSubtitle = id
        player.selectSubtitle(id)
    }

    func toggleFullScreen() {
        togglesFullScreen()
    }

    func readFullScreen() {
        isFullScreen = readsFullScreen()
    }

    func pointerMoved() {
        if !shows { shows = true }
        scheduleHide()
    }

    private func seek(to value: Double) {
        seconds = value
        player.seek(toSeconds: value)
    }

    private func setPlaying(_ playing: Bool) {
        isPlaying = playing
        if playing {
            scheduleHide()
        } else {
            hiding?.cancel()
            shows = true
        }
    }

    private func scheduleHide() {
        hiding?.cancel()
        guard isPlaying, dragged == nil, !adjustingVolume else { return }
        hiding = Task { [weak self, sleep] in
            try? await sleep(Self.hideDelay)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func hide() {
        guard isPlaying, dragged == nil, !adjustingVolume, !NSWorkspace.shared.isVoiceOverEnabled else { return }
        shows = false
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    static func clock(_ seconds: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(Int64(max(0, seconds))).formatted(.time(pattern: pattern).locale(locale))
    }
}

nonisolated enum VideoBarColors {
    static let fill = NSColor(name: nil) { appearance in
        var color = NSColor.windowBackgroundColor
        appearance.performAsCurrentDrawingAppearance {
            color = NSColor.windowBackgroundColor.withAlphaComponent(0.9)
        }
        return color
    }

    static let outline = NSColor(name: nil) { appearance in
        let base: NSColor = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .white : .black
        return base.withAlphaComponent(0.1)
    }
}

struct VideoControlBar: View {
    nonisolated static let space = "videoControlBar"
    static let maxWidth: CGFloat = 640
    static let height: CGFloat = 44
    static let sideMargin: CGFloat = 24
    static let bottomMargin: CGFloat = 12
    static let target: CGFloat = 28
    static let timeWidth: CGFloat = 40
    static let volumeWidth: CGFloat = 72

    @ObservedObject var model: VideoBarModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            playButton
            time(model.elapsedText, label: Text("Elapsed Time", tableName: "Video"))
            timeLine
            time(model.remainingText, label: Text("Remaining Time", tableName: "Video"))
            Image(systemName: "speaker.wave.2")
                .accessibilityHidden(true)
            volume
            if !model.subtitles.isEmpty {
                TrackMenu(
                    title: String(localized: "Subtitles", table: "Video"), symbol: "captions.bubble", tracks: model.subtitles,
                    offersOff: true, selected: model.selectedSubtitle, select: { model.selectSubtitle($0) }
                )
            }
            if !model.audio.isEmpty {
                TrackMenu(
                    title: String(localized: "Audio", table: "Video"), symbol: "waveform", tracks: model.audio,
                    offersOff: false, selected: model.selectedAudio, select: { model.selectAudio($0) }
                )
            }
            fullScreenButton
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(height: Self.height)
        .frame(maxWidth: Self.maxWidth)
        .background {
            Capsule()
                .fill(Color(nsColor: VideoBarColors.fill))
                .shadow(color: .black.opacity(0.18), radius: 4, x: 0, y: 2)
        }
        .overlay {
            Capsule()
                .inset(by: -0.5)
                .strokeBorder(Color(nsColor: VideoBarColors.outline), lineWidth: 0.5)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: CoordinateSpace.named(VideoControlBar.space)) } action: { model.frame = $0 }
        .padding(.horizontal, Self.sideMargin)
        .padding(.bottom, Self.bottomMargin)
        .opacity(model.shows ? 1 : 0)
        .allowsHitTesting(model.shows)
        .accessibilityHidden(!model.shows)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.shows)
        .onAppear { model.readFullScreen() }
    }

    private var playButton: some View {
        Button(
            model.isPlaying ? String(localized: "Pause", table: "Video") : String(localized: "Play", table: "Video"),
            systemImage: model.isPlaying ? "pause.fill" : "play.fill"
        ) { model.togglePlaying() }
            .font(.system(size: 15))
            .buttonStyle(VideoBarButtonStyle())
    }

    private var fullScreenButton: some View {
        Button(
            model.isFullScreen ? String(localized: "Exit Full Screen", table: "Video") : String(localized: "Enter Full Screen", table: "Video"),
            systemImage: model.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        ) { model.toggleFullScreen() }
            .buttonStyle(VideoBarButtonStyle())
    }

    private var timeLine: some View {
        Slider(value: Binding(get: { model.timeLineValue }, set: { model.moveTimeLine(to: $0) }), in: 0...max(model.duration ?? 1, 1)) {
            Text("Timeline", tableName: "Video")
        } onEditingChanged: { editing in
            model.editTimeLine(editing)
        }
        .labelsHidden()
        .disabled(model.duration == nil)
    }

    private var volume: some View {
        Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }), in: 0...1) {
            Text("Volume", tableName: "Video")
        } onEditingChanged: { editing in
            model.editVolume(editing)
        }
        .labelsHidden()
        .frame(width: Self.volumeWidth)
        .padding(.leading, 2)
        .padding(.trailing, 10)
    }

    private func time(_ text: String, label: Text) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: Self.timeWidth)
            .accessibilityLabel(label)
    }
}

private struct TrackMenu: View {
    let title: String
    let symbol: String
    let tracks: [VideoTrack]
    let offersOff: Bool
    let selected: Int?
    let select: (Int?) -> Void

    var body: some View {
        Menu {
            Picker(title, selection: Binding(get: { selected }, set: { select($0) })) {
                if offersOff {
                    Text("Off", tableName: "Video").tag(Int?.none)
                }
                ForEach(tracks) { track in
                    Text(verbatim: track.name).tag(Int?.some(track.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: VideoControlBar.target, height: VideoControlBar.target)
    }
}

private struct VideoBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .frame(width: VideoControlBar.target, height: VideoControlBar.target)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
