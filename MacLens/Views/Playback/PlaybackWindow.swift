import AppKit
import Combine
import MacLensInterface
import SwiftUI

struct PlaybackWindow: ViewModifier {
    let context: ViewerContext
    @Environment(\.animationReader) private var reader
    @Environment(\.motionPhotoFinder) private var finder

    func body(content: Content) -> some View {
        content.modifier(Slot(context: context, animation: AnimationModel(reader: reader) { [zoom = context.zoom] image, request in
            zoom.scroller?.showFrame(image, for: request)
        }, motion: MotionPhotoModel(finder: finder, zoom: context.zoom, messages: context.messages, defaults: context.model.defaults, cropping: context.model.$edit.map(\.isCropping))))
    }

    static func join(_ chain: ActionChain, slideshow: SlideshowModel, animation: AnimationModel, motion: MotionPhotoModel?) {
        chain.join(.playback) { action, repeated, _ in
            slideshow.perform(action, repeated: repeated) ?? motion?.perform(action, repeated: repeated) ?? animation.perform(action, repeated: repeated)
        }
        chain.joinEscape(.playback) { motion?.escape() == true || slideshow.escape() }
    }

    private final class Holder {
        weak var window: NSWindow?
    }

    private struct Slot: ViewModifier {
        let context: ViewerContext
        @StateObject private var animation: AnimationModel
        @StateObject private var motion: MotionPhotoModel
        @Environment(\.contactSheetShows) private var sheetShows
        @State private var holder = Holder()

        init(context: ViewerContext, animation: @autoclosure @escaping () -> AnimationModel, motion: @autoclosure @escaping () -> MotionPhotoModel) {
            self.context = context
            _animation = StateObject(wrappedValue: animation())
            _motion = StateObject(wrappedValue: motion())
        }

        func body(content: Content) -> some View {
            content
                .overlay(alignment: .topLeading) { MotionBadge(model: motion, margins: context.zoom.pictureMargins) }
                .background(WindowAccess { [animation, holder] in
                    animation.view = $0.contentView
                    holder.window = $0
                })
                .onReceive(context.model.restingContent) { [animation, motion] in
                    animation.follow($0)
                    motion.follow($0)
                }
                .onReceive(animation.$phase) { [context, motion] in
                    context.model.setAnimated($0 != .idle)
                    motion.animates = $0 != .idle
                }
                .onReceive(context.slideshow.$isRunning) { [context, motion] in
                    if $0 { motion.stop() }
                    context.model.noteUse(slideshowRuns: $0)
                }
                .onReceive(context.zoom.$state) { [motion] in if $0.hasPicture { motion.scrollerArrived() } }
                .onChange(of: sheetShows) { [motion] in motion.isCovered = $0 }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
                    if (note.object as? NSWindow) === holder.window { context.slideshow.didEnterFullScreen() }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
                    if (note.object as? NSWindow) === holder.window { context.slideshow.didExitFullScreen() }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                    if (note.object as? NSWindow) === holder.window {
                        context.slideshow.windowWillClose()
                        motion.close()
                    }
                }
                .onContinuousHover { phase in
                    if case .active = phase { context.slideshow.pointerMoved() }
                }
                .focusedSceneObject(context.slideshow)
                .onDisappear { [motion] in motion.close() }
                .onAppear { [context, animation, motion, holder] in
                    motion.slideshowRuns = { [slideshow = context.slideshow] in slideshow.isRunning }
                    context.slideshow.bind(context.model, hooks: .live(window: { holder.window }, fade: { [zoom = context.zoom] in
                        zoom.scroller?.fadeTarget = $0
                    }))
                    PlaybackWindow.join(context.chain, slideshow: context.slideshow, animation: animation, motion: motion)
                }
        }
    }
}
