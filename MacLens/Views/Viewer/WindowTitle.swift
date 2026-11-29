import AppKit
import Combine
import Foundation
import SwiftUI

struct WindowTitle: NSViewRepresentable {
    let model: ViewerModel

    func makeNSView(context: Context) -> TitleView { TitleView(model: model) }

    func updateNSView(_ view: TitleView, context: Context) {}

    static func text(_ heading: ViewerModel.Heading) -> String {
        heading.subtitle.isEmpty ? heading.title : "\(heading.title) – \(heading.subtitle)"
    }

    static func show(_ heading: ViewerModel.Heading, in window: NSWindow) {
        let shown = text(heading)
        let retitled = window.title != shown
        if retitled { window.title = shown }
        if window.tab.title != heading.title { window.tab.title = heading.title }
        if window.miniwindowTitle != heading.title { window.miniwindowTitle = heading.title }
        if retitled, !window.isExcludedFromWindowsMenu, window.isVisible || window.isMiniaturized || window.tabbedWindows != nil {
            NSApp.changeWindowsItem(window, title: heading.title, filename: false)
        }
    }

    final class TitleView: NSView {
        private let model: ViewerModel
        private var titling: [AnyCancellable] = []
        private var pending: Timer?

        init(model: ViewerModel) {
            self.model = model
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            pending?.invalidate()
            pending = nil
            titling = window == nil ? [] : [
                model.objectWillChange.sink { [weak self] in self?.schedule() },
                model.defaults.changes { [weak self] in self?.schedule() },
            ]
            if window != nil { schedule() }
        }

        private func schedule() {
            guard pending == nil else { return }
            let timer = Timer(timeInterval: 0, target: self, selector: #selector(retitle), userInfo: nil, repeats: false)
            RunLoop.main.add(timer, forMode: .common)
            pending = timer
        }

        @objc private func retitle() {
            pending = nil
            guard let window, let heading = model.shownHeading() else { return }
            WindowTitle.show(heading, in: window)
            if model.windows.shownTitle != heading { model.windows.shownTitle = heading }
        }
    }
}
