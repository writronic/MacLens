import CoreGraphics
import Foundation
import MacLensInterface

struct StatusFacts: Equatable {
    enum Fact: Equatable {
        case text(String)
        case zoom
        case time
    }

    static let height: CGFloat = 36

    var pixelSize: CGSize?
    var fileSize: Int64?
    var format: String?
    var zoom = false
    var time = false
    var picture: URL?
    var page = 0
    var partner: URL?

    static func on(showsStatusBar: Bool, interfaceHidden: Bool) -> Bool { showsStatusBar && !interfaceHidden }

    static func drawn(on: Bool, hasContent: Bool, fullScreen: Bool, slideshowRuns: Bool) -> Bool {
        on && hasContent && !fullScreen && !slideshowRuns
    }

    static func shown(_ facts: StatusFacts, timed: Bool = false) -> StatusFacts {
        var facts = facts
        facts.time = timed
        return facts
    }

    func percent(_ state: ZoomState) -> Int? {
        guard zoom, state.hasPicture, let shown = state.shown, shown.url == picture, shown.page == page, state.partner?.url == partner else { return nil }
        return state.percent
    }

    static func format(of url: URL) -> String? {
        let ext = url.pathExtension
        return ext.isEmpty ? nil : ext.uppercased()
    }

    func rows(locale: Locale = .current) -> [[Fact]] {
        let withRatio = pixelSize.flatMap { PictureTitle.sizeText($0, locale: locale) }.map(Fact.text)
        let size = pixelSize.flatMap { PictureTitle.sizeText($0, ratio: false, locale: locale) }.map(Fact.text)
        let bytes = fileSize.map { Fact.text(InspectorFormat.fileSize($0, locale: locale)) }
        let kind = format.map(Fact.text)
        let end: Fact? = zoom ? .zoom : time ? .time : nil
        let levels: [[Fact?]] = [[withRatio, bytes, kind, end], [size, bytes, kind, end], [size, bytes, end], [size, end], [size]]
        var rows: [[Fact]] = []
        for level in levels {
            let row = level.compactMap { $0 }
            if row != rows.last { rows.append(row) }
        }
        return rows
    }
}
