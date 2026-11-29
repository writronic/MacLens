import Combine
import SwiftUI

nonisolated enum ArchiveStepsKey: EnvironmentKey {
    static var defaultValue: ArchiveSteps? { nil }
}

extension EnvironmentValues {
    var archiveSteps: ArchiveSteps? {
        get { self[ArchiveStepsKey.self] }
        set { self[ArchiveStepsKey.self] = newValue }
    }
}

struct ArchivesWindow: ViewModifier {
    let context: ViewerContext

    func body(content: Content) -> some View {
        content.modifier(Slot(context: context, steps: ArchiveSteps(model: context.model)))
    }

    static func perform(_ action: Action, repeated: Bool, steps: ArchiveSteps) -> Bool? {
        guard action == .nextArchive || action == .previousArchive else { return nil }
        guard steps.model.canStepArchive else { return false }
        if !repeated { steps.step(forward: action == .nextArchive) }
        return true
    }

    private struct Slot: ViewModifier {
        let context: ViewerContext
        @StateObject private var steps: ArchiveSteps
        @StateObject private var asker = ArchivePasswordAsker()
        @AppStorage private var showsStrip: Bool
        @State private var showsStripHere: Bool?
        @AppStorage private var stripEdge: GalleryOptions.Edge
        @Environment(\.slideshowRuns) private var slideshowRuns

        init(context: ViewerContext, steps: @autoclosure @escaping () -> ArchiveSteps) {
            self.context = context
            let defaults = context.model.defaults
            _showsStrip = AppStorage(wrappedValue: GalleryOptions.showsThumbnails.fallback, GalleryOptions.showsThumbnails.key, store: defaults)
            _stripEdge = AppStorage(wrappedValue: GalleryOptions.galleryEdge.fallback, GalleryOptions.galleryEdge.key, store: defaults)
            _steps = StateObject(wrappedValue: steps())
        }

        private var strip: GalleryOptions.Edge? {
            (showsStripHere ?? showsStrip) && !slideshowRuns && !context.model.isCropping ? stripEdge : nil
        }

        func body(content: Content) -> some View {
            content
                .onReceive(context.model.$windows.map(\.showsStrip).removeDuplicates()) { showsStripHere = $0 }
                .overlay {
                    if let progress = context.model.archives.session?.progress {
                        GeometryReader { proxy in
                            ArchiveProgressChip(progress: progress, messages: context.model.messages, strip: strip, areaWidth: proxy.size.width)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .background(WindowAccess { [asker] in asker.window = $0 })
                .focusedSceneObject(steps)
                .environment(\.archiveSteps, steps)
                .onAppear { [context, steps, asker] in
                    context.model.archives.askPassword = { await asker.ask($0, retry: $1) }
                    context.chain.join(.archives) { action, repeated, _ in ArchivesWindow.perform(action, repeated: repeated, steps: steps) }
                }
        }
    }
}
