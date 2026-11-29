import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct VideoCannotPlay: View {
    static let stillWidth: CGFloat = 480
    static let stillHeight: CGFloat = 270
    static let iconSide: CGFloat = 128
    static let quickTime = "com.apple.QuickTimePlayerX"

    let url: URL
    let poster: CGImage?
    var engineFailed = false
    var system = OpenWith.live
    @ObservedObject var engine = MacLensApp.settings.videoEngine
    var showSettings: () -> Void = { MacLensApp.settings.show(pane: .video) }
    @State private var app: OpenWith.App?
    @State private var appsKnown = false
    @State private var engineSeen = false

    var body: some View {
        VStack(spacing: 16) {
            picture
            VStack(spacing: 6) {
                Text("Unable to Play Video", tableName: "Video")
                    .font(.title3.weight(.semibold))
                if engineSeen && VideoEngineRowModel.cannotLoad(engine.state) {
                    Text("MacLens’s engine could not load. You can fix this in Settings.", tableName: "Video")
                        .foregroundStyle(.secondary)
                } else if engineSeen && engine.choice == .apple && !engineFailed {
                    Text("MacLens’s engine can play this file.", tableName: "Video")
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
            .disabled(!appsKnown)
            .opacity(appsKnown ? 1 : 0)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            app = Self.otherApp(in: await system.lookUp(url))
            appsKnown = true
        }
        .task { await engine.follow { engineSeen = true } }
    }

    @ViewBuilder private var picture: some View {
        if let poster {
            Color.clear
                .aspectRatio(Self.stillWidth / Self.stillHeight, contentMode: .fit)
                .frame(maxWidth: Self.stillWidth, maxHeight: Self.stillHeight)
                .overlay { Image(decorative: poster, scale: 1).resizable().scaledToFill() }
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            Image(nsImage: Self.icon(of: url))
                .resizable()
                .frame(width: Self.iconSide, height: Self.iconSide)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var buttons: some View {
        Button { showSettings() } label: { Text("Video Engine Settings…", tableName: "Video") }
        if let app {
            Button(Self.title(of: nil)) { openFile(in: nil) }
            Button(Self.title(of: app)) { openFile(in: app) }
                .keyboardShortcut(.defaultAction)
        } else {
            Button(Self.title(of: nil)) { openFile(in: nil) }
                .keyboardShortcut(.defaultAction)
        }
    }

    private func openFile(in app: OpenWith.App?) {
        Task { [url, system] in await Self.open(url, in: app, system) }
    }

    static func icon(of file: URL) -> NSImage {
        NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .movie)
    }

    static func otherApp(in apps: [OpenWith.App], identify: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier }) -> OpenWith.App? {
        apps.first { identify($0.url) != quickTime }
    }

    static func title(of app: OpenWith.App?) -> String {
        guard let app else { return String(localized: "Open With…", table: "Video") }
        return String(localized: "Open in \(app.name)", table: "Video")
    }

    static func open(_ file: URL, in app: OpenWith.App?, _ system: OpenWith) async {
        guard let target = app?.url ?? system.chooseApp() else { return }
        if await !system.open(file, target) { system.beep() }
    }
}
