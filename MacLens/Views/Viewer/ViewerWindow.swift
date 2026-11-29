import AppKit
import Combine
import Foundation
import MacLensInterface
import SwiftUI
import UniformTypeIdentifiers

struct ViewerRoot: View {
    let delegate: AppDelegate
    let types: [UTType]
    @Environment(\.imageCache) private var cache
    @Environment(\.folderLister) private var lister
    @Environment(\.folderWatcher) private var watcher
    @Environment(\.archiveReader) private var archives

    var body: some View {
        ViewerWindow(
            model: delegate.windows.takePrepared() ?? ViewerModel(cache: cache, lister: lister, watcher: watcher, archives: archives, types: types, defaults: .standard),
            zoom: ZoomModel(cache: cache),
            delegate: delegate
        )
        .onAppear { delegate.archives = archives }
    }
}

struct ViewerWindow: View {
    @StateObject private var model: ViewerModel
    @StateObject private var zoom: ZoomModel
    @StateObject private var chain = ActionChain()
    @StateObject private var slideshow = SlideshowModel()
    @ObservedObject private var keymaps = StoredKeymap.shared
    let delegate: AppDelegate
    @State private var targeted = false

    init(model: @autoclosure @escaping () -> ViewerModel, zoom: @autoclosure @escaping () -> ZoomModel, delegate: AppDelegate) {
        _model = StateObject(wrappedValue: model())
        _zoom = StateObject(wrappedValue: zoom())
        self.delegate = delegate
    }

    private var context: ViewerContext {
        ViewerContext(model: model, zoom: zoom, messages: model.messages, chain: chain, delegate: delegate, slideshow: slideshow)
    }

    var body: some View {
        Group {
            switch model.content {
            case .empty: EmptyViewerView(model: model, targeted: targeted)
            case .loading: LoadingView()
            case .picture(let decoded, let request):
                ZoomedPicture(decoded: model.edit.render ?? decoded, request: request, orientation: model.orientation, zoom: zoom, rendered: model.edit.render != nil, renderDetail: model.edit.renderDetail, slideshow: slideshow.isRunning, rotates: !model.isCropping, partner: model.windows.partner) { [model] in
                    if $0 < 0 { model.previous() } else { model.next() }
                } turn: { [model] in
                    model.turn(to: model.orientation.degrees + 90 * $0)
                } perform: { [chain] in
                    _ = chain.perform($0, repeated: false, at: $1)
                }
                .frame(minWidth: WindowFit.minimumContent.width, minHeight: WindowFit.minimumContent.height)
                .modifier(SlowStepSign(shown: model.slowStep && !slideshow.isRunning))
            case .cannotOpen(let name, let error): CannotOpenView(name: name, error: error)
            case .emptyFolder(let name): EmptyFolderView(model: model, name: name)
            case .video(let url): VideoStage(url: url, context: context)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(slideshow.isRunning ? Color.black : Color(nsColor: .windowBackgroundColor))
        .overlay { DropRing(targeted: ringShows) }
        .overlay { MessageOverlay(model: model.messages) }
        .modifier(FileActionsWindow(context: context))
        .modifier(ViewToolsWindow(context: context))
        .modifier(FoldersWindow(context: context))
        .modifier(PlaybackWindow(context: context))
        .modifier(InspectorWindow(context: context))
        .modifier(EditWindow(context: context))
        .modifier(ArchivesWindow(context: context))
        .modifier(GalleryWindow(context: context))
        .modifier(WindowsWindow(context: context))
        .environment(\.slideshowRuns, slideshow.isRunning)
        .onChange(of: zoom.state.percent) { ZoomPercent.show($0, in: model.messages) }
        .background(ViewerKeys(keymap: keymaps.keymap, closes: { [chain] in chain.escape() }, picture: { [delegate, model, zoom] in delegate.windows.gallery(of: model)?.showsContactSheet == true ? nil : zoom.scroller }, released: { [model] in model.endHeldRun() }) { [chain] in chain.perform($0, repeated: $1, at: $2) })
        .background(WindowMetrics { model.measured($0) })
        .background(WindowAccess { $0.allowFullScreen() })
        .background(WindowTitle(model: model))
        .dropDestination(for: URL.self) { urls, _ in
            delegate.windows.dropped(urls, on: model)
        } isTargeted: {
            targeted = $0
        }
        .alert(
            Self.title(of: model.problem),
            isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.dismissProblem() } }),
            presenting: model.problem
        ) { _ in
            Button("OK") {}
        } message: { problem in
            Text(problem.kind == .archive ? ArchiveAlert.detail(of: problem) : problem.error.reason(folder: problem.kind != .file))
        }
        .focusedSceneObject(model.menu)
        .focusedSceneObject(zoom.menu)
        .onAppear {
            chain.join(.viewer) { [model] in model.perform($0, repeated: $1, at: $2) ? true : nil }
            chain.join(.zoom) { [zoom] action, _, _ in zoom.perform(action) ? true : nil }
        }
    }

    private var ringShows: Bool {
        if case .empty = model.content { return false }
        return targeted
    }

    private static func title(of problem: ViewerModel.Problem?) -> Text {
        guard let problem else { return Text(verbatim: "") }
        return switch problem.kind {
        case .file: Text("MacLens can’t open “\(problem.name)”.")
        case .folder: Text("MacLens can’t open the folder “\(problem.name)”.")
        case .otherPictures: Text("MacLens can’t show the other images in “\(problem.name)”.")
        case .download: Text(problem.downloadTitle)
        case .archive: Text(ArchiveAlert.title(of: problem))
        }
    }
}
