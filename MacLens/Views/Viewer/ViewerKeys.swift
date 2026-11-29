import AppKit
import Foundation
import SwiftUI

struct ViewerKeys: NSViewRepresentable {
    let keymap: Keymap
    let closes: @MainActor () -> Bool
    let picture: @MainActor () -> PictureScroller?
    let released: @MainActor () -> Void
    let perform: @MainActor (Action, Bool, TimeInterval) -> Bool

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.keymap = keymap
        view.closes = closes
        view.picture = picture
        view.released = released
        view.perform = perform
    }

    final class KeyView: NSView {
        var keymap = Keymap()
        var perform: @MainActor (Action, Bool, TimeInterval) -> Bool = { _, _, _ in false }
        var closes: @MainActor () -> Bool = { false }
        var picture: @MainActor () -> PictureScroller? = { nil }
        var released: @MainActor () -> Void = {}
        var defaults = UserDefaults.standard
        var isFullScreen: (NSWindow) -> Bool = { $0.styleMask.contains(.fullScreen) }
        var leaveFullScreen: (NSWindow) -> Void = { $0.toggleFullScreen(nil) }
        var wheelTarget: (NSWindow, NSEvent) -> NSView? = { $0.contentView?.superview?.hitTest($1.locationInWindow) }
        static let events: NSEvent.EventTypeMask = [.keyDown, .keyUp, .leftMouseDown, .otherMouseDown, .scrollWheel, .swipe]
        let pointer = PointerNavigation()
        private var monitor: Any?
        private var heldKeyCode: UInt16?
        private var notches = WheelNotches()

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: Self.events) { [weak self] event in
                guard let self, event.window === self.window, self.handles(event) else { return event }
                return nil
            }
        }

        func handles(_ event: NSEvent) -> Bool {
            if event.type == .leftMouseDown {
                focus(on: event)
                return false
            }
            if event.type == .keyUp {
                if event.keyCode == heldKeyCode {
                    heldKeyCode = nil
                    released()
                }
                return false
            }
            guard !AutoScroll.owns(event) else { return false }
            if event.type == .swipe {
                let deltaX = event.deltaX
                return deltaX != 0 && gestureSwipe(deltaX: deltaX, inverted: event.isDirectionInvertedFromDevice, time: event.timestamp)
            }
            let isKey = event.type == .keyDown
            if isKey, event.keyCode == 53 { return escape(event) }
            if event.type == .scrollWheel {
                if overlayWheel(event) || swipe(event) { return true }
                guard isNotch(event), targetIsFree(event) else { return false }
            }
            guard let trigger = Trigger(event), let action = keymap.action(for: trigger) else { return false }
            if action.inMenu, keymap.menuTrigger(action) == trigger { return false }
            if event.type == .scrollWheel, action != .zoomIn, action != .zoomOut, !notches.takes(event) { return true }
            if isKey, trigger.isBare, window?.firstResponder is NSText { return false }
            let repeated = isKey && event.isARepeat
            if isKey, panned(by: event, action, repeated: repeated) { return true }
            if perform(action, repeated, event.timestamp) { return took(event, repeated: repeated) }
            guard isKey else { return false }
            let step: Action
            switch action {
            case .pageDown: step = .next
            case .playPause where picture()?.shown != nil: step = .next
            case .pageUp: step = .previous
            default: return false
            }
            return perform(step, repeated, event.timestamp) && took(event, repeated: repeated)
        }

        private func focus(on event: NSEvent) {
            guard let window, let content = window.contentView, let editor = window.firstResponder as? NSText,
                  !editor.isDescendant(of: content), wheelTarget(window, event)?.isDescendant(of: content) == true else { return }
            window.makeFirstResponder(picture()?.subviews.first { $0 is CropOverlay } ?? self)
        }

        private func took(_ event: NSEvent, repeated: Bool) -> Bool {
            heldKeyCode = repeated ? event.keyCode : nil
            return true
        }

        private func panned(by event: NSEvent, _ action: Action, repeated: Bool) -> Bool {
            guard action == .next || action == .previous, Trigger.modifiers(event.modifierFlags).isEmpty,
                  let scroller = picture(), !scroller.subviews.contains(where: { $0 is CropOverlay }) else { return false }
            let direction: CGPoint
            switch event.specialKey {
            case .leftArrow?: direction = CGPoint(x: -1, y: 0)
            case .rightArrow?: direction = CGPoint(x: 1, y: 0)
            case .upArrow?: direction = CGPoint(x: 0, y: -1)
            case .downArrow?: direction = CGPoint(x: 0, y: 1)
            default: return false
            }
            if scroller.pan(by: direction) { return true }
            return repeated && !scroller.isFrozen && scroller.pans(vertically: direction.y != 0)
        }

        private func pictureUnder(_ event: NSEvent) -> PictureScroller? {
            guard let window, let scroller = picture(), scroller.window === window,
                  scroller.bounds.contains(scroller.convert(event.locationInWindow, from: nil)) else { return nil }
            return scroller
        }

        private func overlayWheel(_ event: NSEvent) -> Bool {
            guard let scroller = pictureUnder(event) else { return false }
            let action = scroller.wheelAction(for: event)
            guard action == .zoom || action == .scroll, targetIsFree(event) else { return false }
            scroller.scrollWheel(with: event)
            return true
        }

        private func isNotch(_ event: NSEvent) -> Bool {
            WheelSource.classify(event, scrolling: KeymapOptions.scrolling.read(defaults)) == .mouseWheel
                && event.phase.isEmpty && event.momentumPhase.isEmpty
        }

        private func targetIsFree(_ event: NSEvent) -> Bool {
            guard let window, let content = window.contentView else { return false }
            let target = wheelTarget(window, event)
            return (target?.isDescendant(of: content) ?? true) && !Self.ownsWheel(target)
        }

        private func swipe(_ event: NSEvent) -> Bool {
            let time = event.timestamp
            return pointer.swiped(event, when: { targetIsFree(event) && pictureUnder(event)?.canPan != true }) { [weak self] offset in
                _ = self?.perform(offset < 0 ? .previous : .next, false, time)
            }
        }

        func gestureSwipe(deltaX: CGFloat, inverted: Bool, time: TimeInterval) -> Bool {
            guard let offset = SwipeStep.offset(swipeDeltaX: deltaX, invertedFromDevice: inverted) else { return false }
            return perform(offset < 0 ? .previous : .next, false, time)
        }

        static func ownsWheel(_ view: NSView?) -> Bool {
            var view = view
            while let current = view {
                if current is NSScrollView || current is WheelOwner { return true }
                view = current.superview
            }
            return false
        }

        private func escape(_ event: NSEvent) -> Bool {
            guard let window, !(window.firstResponder is NSText),
                  event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
            if closes() { return true }
            let full = isFullScreen(window)
            let leaves = ViewToolsOptions.escLeavesFullScreen.read(defaults)
            if EscapeRoute.resolve(isFullScreen: full, leavesFullScreen: leaves, isRepeat: event.isARepeat) == .leaveFullScreen {
                leaveFullScreen(window)
            }
            return full && leaves
        }
    }
}

protocol WheelOwner {}

extension VideoWheelView: WheelOwner {}
