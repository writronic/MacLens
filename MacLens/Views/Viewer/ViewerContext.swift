import Combine
import Foundation

struct ViewerContext {
    let model: ViewerModel
    let zoom: ZoomModel
    let messages: MessageModel
    let chain: ActionChain
    let delegate: AppDelegate
    let slideshow: SlideshowModel
}

@MainActor
final class ActionChain: ObservableObject {
    enum Link: CaseIterable {
        case edit, gallery, viewTools, viewer, folders, fileActions, archives, video, playback, inspector, zoom
    }

    typealias Handler = @MainActor (Action, Bool, TimeInterval) -> Bool?

    typealias Closer = @MainActor () -> Bool

    private(set) var links: [Link: Handler] = [:]
    private(set) var closers: [Link: Closer] = [:]

    func join(_ link: Link, _ handler: @escaping Handler) { links[link] = handler }

    func joinEscape(_ link: Link, _ closer: @escaping Closer) { closers[link] = closer }

    func escape() -> Bool { Link.allCases.contains { closers[$0]?() == true } }

    func perform(_ action: Action, repeated: Bool, at time: TimeInterval) -> Bool {
        for link in Link.allCases {
            if let answer = links[link]?(action, repeated, time) { return answer }
        }
        return false
    }
}
