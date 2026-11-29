import CoreGraphics
import Foundation
import MacLensInterface

struct PictureFacts: Equatable {
    var url: URL
    var page: Int
    var fileSize: Int64?
}

struct WindowsViewerState {
    let id = ViewerID()
    var showsStrip: Bool?
    var facts: PictureFacts?
    var shownTitle: ViewerModel.Heading?
    var sideBySide = false
    var partner: SidePartner?
    var refusedPartner: URL?
    var inUse = true
    var slideshowRuns = false
}

extension ViewerModel {
    @concurrent
    static func fileSize(of url: URL) async -> Int64? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
    }

    func showPicture(_ decoded: DecodedImage, request: ImageRequest, fileSize: Int64?, partner: SidePartner? = nil) {
        let pairChanged = partner?.request.url != windows.partner?.request.url
        if partner != nil || windows.partner != nil { windows.partner = partner }
        content = .picture(decoded, request: request)
        let facts = PictureFacts(url: request.url, page: request.page, fileSize: fileSize)
        if windows.facts != facts { windows.facts = facts }
        if pairChanged { retitle() }
    }

    private var pairing: Bool {
        guard windows.sideBySide, pageCount == 1, files.indices.contains(index), let partner = SidePair.partner(of: index, count: files.count) else { return false }
        return !lister.isVideo(files[index]) && !lister.isVideo(files[partner])
    }

    var stepSize: Int { pairing ? 2 : 1 }

    var keepsNeighbours: Bool { windows.inUse || windows.slideshowRuns }

    func noteUse(inUse: Bool? = nil, slideshowRuns: Bool? = nil) {
        let before = keepsNeighbours
        if let inUse, inUse != windows.inUse { windows.inUse = inUse }
        if let slideshowRuns, slideshowRuns != windows.slideshowRuns { windows.slideshowRuns = slideshowRuns }
        guard keepsNeighbours != before, files.indices.contains(index) else { return }
        let window = keptWindow()
        kept = Set(window.map(\.url))
        Task { [cache, id = windows.id] in await cache.keep(window, for: id) }
    }

    var lastStop: Int { windows.sideBySide ? SidePair.last(count: files.count) : files.count - 1 }

    var wantedPartner: Int? {
        guard pairing, !isCropping, let partner = SidePair.partner(of: index, count: files.count) else { return nil }
        if let session = archives.session, session.isUndecided(files[partner]) || session.isUnreadable(files[partner]) { return nil }
        return partner
    }

    func loadedPartner() async -> SidePartner? {
        guard let wanted = wantedPartner else { return nil }
        let request = ImageRequest(url: files[wanted], fitting: reading?.box, colorSpace: reading?.colorSpace, dynamicRange: reading?.dynamicRange ?? .standard)
        do {
            let decoded = try await cache.load(request)
            if windows.refusedPartner != nil { windows.refusedPartner = nil }
            return SidePartner(decoded: decoded, request: request)
        } catch {
            if !Task.isCancelled { windows.refusedPartner = request.url }
            return nil
        }
    }

    func partnerOutOfStep(forgetting: Set<URL> = []) -> Bool {
        guard case .picture = content else { return false }
        let wanted = wantedPartner.map { files[$0] }
        let shown = windows.partner?.request.url ?? windows.refusedPartner
        guard wanted?.standardizedFileURL.path == shown?.standardizedFileURL.path else { return wanted != nil || windows.partner != nil }
        return forgetting.contains { $0.standardizedFileURL.path == shown?.standardizedFileURL.path }
    }

    private var titlePartner: SidePartner? {
        guard case .picture = content, let partner = windows.partner, let wanted = wantedPartner,
              files[wanted].standardizedFileURL.path == partner.request.url.standardizedFileURL.path else { return nil }
        return partner
    }

    func toggleSideBySide() {
        guard !isCropping else { return }
        windows.sideBySide.toggle()
        defaults.set(windows.sideBySide, forKey: WindowsOptions.opensSideBySide.key)
        retitle()
        guard hasPicture, pageCount == 1, files.count >= 2 else { return }
        show()
    }

    func pairPointSize(beside decoded: DecodedImage) -> CGSize {
        guard let partner = windows.partner else { return decoded.pointSize }
        return SidePair.layout(decoded.pointSize, partner.decoded.pointSize).size
    }

    var pictureTitle: PictureTitle? {
        guard fileActions.progressTitle == nil, fileActions.untitled == nil, files.indices.contains(index) else { return nil }
        let session = archives.session
        let partner = titlePartner
        return PictureTitle(
            name: session?.opened.archive.lastPathComponent ?? files[index].lastPathComponent,
            position: index + 1, count: files.count,
            partner: partner?.request.url.lastPathComponent,
            partnerPosition: partner == nil ? nil : SidePair.partner(of: index, count: files.count).map { $0 + 1 },
            inArchive: session != nil,
            page: page, pageCount: pageCount, edited: edit.edited
        )
    }

    func shownHeading() -> Heading? {
        guard var picture = pictureTitle else { return heading }
        if WindowsOptions.showsFullPath.read(defaults) { picture.path = documentURL?.path }
        if case .picture(_, let request) = content {
            guard showsFile(request.url), request.page == page else { return nil }
        }
        return Heading(title: picture.title(), subtitle: picture.subtitle())
    }

    var hasStatusContent: Bool { hasPicture || hasVideo || !files.isEmpty }

    var statusFacts: StatusFacts {
        guard pictureTitle != nil else { return StatusFacts() }
        switch content {
        case .picture(let decoded, let request):
            if let partner = titlePartner { return StatusFacts(zoom: true, picture: request.url, page: request.page, partner: partner.request.url) }
            let fileSize = windows.facts.flatMap { $0.url == request.url && $0.page == request.page ? $0.fileSize : nil }
            return StatusFacts(
                pixelSize: decoded.pixelSize, fileSize: fileSize, format: StatusFacts.format(of: request.url), zoom: true, picture: request.url, page: request.page
            )
        case .video(let url): return StatusFacts(format: StatusFacts.format(of: url))
        default: return StatusFacts()
        }
    }
}
