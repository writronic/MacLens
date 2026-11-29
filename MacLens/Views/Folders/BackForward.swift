import Foundation
import MacLensInterface

extension ViewerModel {
    func goBack() { walk(ahead: false) }

    func goForward() { walk(ahead: true) }

    func walk(ahead: Bool) {
        let previous = walking
        let lister = lister
        walking = Task {
            await previous?.value
            let before = history
            var walked = before
            let url: URL?
            if ahead {
                url = await walked.forward { await lister.exists($0) }
            } else {
                url = await walked.back { await lister.exists($0) }
            }
            guard history == before else { return }
            guard url == nil || !asksToLeave({ self.walk(ahead: ahead) }) else { return }
            history = walked
            if url != nil { visit(walked.entries[walked.cursor], undoing: before) }
        }
    }

    private func visit(_ entry: ViewHistory.Entry, undoing before: ViewHistory) {
        let url = entry.url
        if let title = entry.untitled { return openUntitled(url, title: title) }
        if let page = entry.page { return visitPage(of: url, at: page, undoing: before) }
        let path = url.path
        guard let found = files.firstIndex(where: { $0.path == path }) else { return open(url) }
        opening?.cancel()
        go(to: found, forward: found > index)
    }
}
