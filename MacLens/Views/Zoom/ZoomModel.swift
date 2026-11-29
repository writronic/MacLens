import AppKit
import Combine
import CoreGraphics
import Foundation
import MacLensInterface

struct ZoomState: Equatable {
    var percent = 100
    var isFitted = false
    var canZoomIn = false
    var canZoomOut = false
    var hasPicture = false
    var shown: ImageRequest?
    var partner: ImageRequest?
}

struct PictureMargins: Equatable {
    var left: CGFloat = 0
    var right: CGFloat = 0
    var top: CGFloat = 0
}

@MainActor
final class PictureMarginsModel: ObservableObject {
    @Published private(set) var margins = PictureMargins()

    func update(_ next: PictureMargins) {
        if next != margins { margins = next }
    }
}

@MainActor
final class ZoomModel: ObservableObject {
    @Published private(set) var state = ZoomState()
    @Published var isFrozen = false {
        didSet {
            scroller?.isFrozen = isFrozen
            menu.refresh()
        }
    }
    private(set) lazy var menu = ZoomMenu(zoom: self)
    var pictureMenu: @MainActor (URL) -> NSMenu? = { _ in nil } {
        didSet { scroller?.contextMenu = pictureMenu }
    }
    var fileDrag: @MainActor (PictureScroller, NSEvent) -> Bool = { _, _ in false } {
        didSet { scroller?.fileDrag = fileDrag }
    }
    private(set) weak var scroller: PictureScroller?
    private(set) var fetching: Task<Void, Never>?
    private var asked: ImageRequest?
    private var askedReloads = 0
    private(set) var partnerFetching: Task<Void, Never>?
    private var partnerAsked: ImageRequest?
    private var partnerAskedReloads = 0
    private let cache: any ImageCaching
    let navigator: ZoomNavigatorModel
    let pictureMargins = PictureMarginsModel()
    var defaults = UserDefaults.standard
    var beep: () -> Void = { NSSound.beep() }
    var presentsZoomToPercent: @MainActor (ZoomModel) -> Void = { zoom in
        NumberPanel.shared.show(title: String(localized: "Zoom to Percent", table: "Zoom"), text: zoom.percentText) { [weak zoom] in
            zoom?.zoom(toTyped: $0) ?? false
        }
    }

    init(cache: any ImageCaching, navigator: ZoomNavigatorModel = ZoomNavigatorModel()) {
        self.cache = cache
        self.navigator = navigator
    }

    func attach(_ scroller: PictureScroller) {
        if scroller !== self.scroller {
            self.scroller = scroller
            scroller.changed = { [weak self] in self?.refresh() }
            scroller.contextMenu = pictureMenu
            scroller.fileDrag = fileDrag
        }
        scroller.isFrozen = isFrozen
        refresh()
    }

    func detach(_ scroller: PictureScroller) {
        guard scroller === self.scroller else { return }
        self.scroller = nil
        fetching?.cancel()
        fetching = nil
        asked = nil
        partnerFetching?.cancel()
        partnerFetching = nil
        partnerAsked = nil
        refresh()
    }

    func zoomIn() {
        guard !isFrozen else { return }
        scroller?.step(zoomingIn: true)
        refresh()
    }

    func zoomOut() {
        guard !isFrozen else { return }
        scroller?.step(zoomingIn: false)
        refresh()
    }

    func actualSize() {
        guard !isFrozen else { return }
        scroller?.zoom(to: 1)
        refresh()
    }

    var percentText: String { ZoomPercent.text(state.percent) }

    func zoomToPercent() {
        guard !isFrozen, scroller?.shown != nil else { return }
        presentsZoomToPercent(self)
    }

    func zoom(toPercent percent: Int) {
        guard !isFrozen else { return }
        scroller?.zoom(to: CGFloat(percent) / 100)
        refresh()
    }

    func zoom(toTyped text: String, locale: Locale = .current) -> Bool {
        let number = NumberPanel.numbers(in: locale).number(from: text.trimmingCharacters(in: Self.percentSigns))
        guard !isFrozen, scroller?.shown != nil, let percent = number?.intValue, percent >= 1 else {
            beep()
            return false
        }
        zoom(toPercent: percent)
        return true
    }

    private static let percentSigns = CharacterSet(charactersIn: "%\u{066A}\u{FE6A}\u{FF05}\u{200E}\u{200F}\u{061C}").union(.whitespacesAndNewlines)

    func zoomToFit() {
        guard !isFrozen, let scroller else { return }
        scroller.zoom(to: scroller.fit)
        refresh()
    }

    func choose(_ mode: FitMode) {
        guard !isFrozen else { return }
        if ZoomOptions.fit.read(defaults) == mode { zoomToFit() } else { defaults.set(mode.rawValue, forKey: ZoomOptions.fit.key) }
    }

    func pan(toCentre fraction: CGPoint) {
        guard !isFrozen else { return }
        scroller?.pan(toCentre: fraction)
    }

    func perform(_ action: Action) -> Bool {
        guard let scroller, scroller.shown != nil else { return false }
        if isFrozen { return Self.frozenActions.contains(action) }
        switch action {
        case .zoomIn: zoomIn()
        case .zoomOut: zoomOut()
        case .actualSize: actualSize()
        case .zoomToPercent: zoomToPercent()
        case .zoomToFit: choose(.window)
        case .fitWidth: choose(.width)
        case .fitHeight: choose(.height)
        case .fillWindow: choose(.fill)
        case .pageDown, .playPause: return scroller.page(by: 1)
        case .pageUp: return scroller.page(by: -1)
        case .scrollToTop: return scroller.scrollToEnd(bottom: false)
        case .scrollToBottom: return scroller.scrollToEnd(bottom: true)
        default: return false
        }
        return true
    }

    private static let frozenActions: [Action] = [.zoomIn, .zoomOut, .actualSize, .zoomToPercent, .zoomToFit, .fitWidth, .fitHeight, .fillWindow, .pageDown, .playPause, .pageUp, .scrollToTop, .scrollToBottom]

    func refresh() {
        guard let scroller, let shown = scroller.shown else {
            publish(ZoomState())
            pictureMargins.update(PictureMargins())
            navigator.update(box: ZoomNavigatorModel.unit, magnification: 0, isFitted: true)
            return
        }
        if let asked, asked.url != shown.url || asked.page != shown.page || askedReloads != scroller.reloads {
            fetching?.cancel()
            fetching = nil
            self.asked = nil
        }
        if !scroller.isLive {
            let zoom = scroller.magnification
            publish(ZoomState(
                percent: Int((zoom * 100).rounded()),
                isFitted: scroller.isFitted,
                canZoomIn: zoom < scroller.maxMagnification,
                canZoomOut: zoom > scroller.minMagnification,
                hasPicture: true,
                shown: shown,
                partner: scroller.partner?.request
            ))
        }
        navigator.update(box: scroller.visibleFraction, magnification: scroller.magnification, isFitted: scroller.isFitted)
        pictureMargins.update(scroller.margins)
        fetchPartnerDetail(for: scroller)
        guard let wanted = scroller.wantedDetail, wanted != asked else { return }
        asked = wanted
        askedReloads = scroller.reloads
        fetching?.cancel()
        fetching = fetch(wanted)
    }

    private func fetchPartnerDetail(for scroller: PictureScroller) {
        let partner = scroller.partner?.request
        if let partnerAsked, partnerAsked.url != partner?.url || partnerAsked.page != partner?.page || partnerAskedReloads != scroller.reloads {
            partnerFetching?.cancel()
            partnerFetching = nil
            self.partnerAsked = nil
        }
        guard let wanted = scroller.wantedPartnerDetail, wanted != partnerAsked else { return }
        partnerAsked = wanted
        partnerAskedReloads = scroller.reloads
        partnerFetching?.cancel()
        partnerFetching = fetch(wanted)
    }

    private func fetch(_ wanted: ImageRequest) -> Task<Void, Never> {
        let cache = cache
        return Task { [weak self] in
            guard let decoded = try? await cache.load(wanted), !Task.isCancelled else { return }
            self?.scroller?.adopt(decoded.image, for: wanted)
        }
    }

    private func publish(_ next: ZoomState) {
        guard next != state else { return }
        state = next
        menu.refresh()
    }
}
