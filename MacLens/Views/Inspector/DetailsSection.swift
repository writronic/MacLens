import AppKit
import Foundation
import MacLensInterface
import SwiftUI

nonisolated extension MetadataText {
    var label: String {
        switch self {
        case .title: String(localized: "Title", table: "Inspector")
        case .subject: String(localized: "Headline", table: "Inspector")
        case .authors: String(localized: "Creator", table: "Inspector")
        case .copyright: String(localized: "Copyright", table: "Inspector")
        case .software: String(localized: "Software", table: "Inspector")
        case .comment: String(localized: "Caption", table: "Inspector")
        }
    }

    var prompt: String {
        switch self {
        case .title: String(localized: "Add a Title", table: "Inspector")
        case .comment: String(localized: "Add a Caption", table: "Inspector")
        default: ""
        }
    }

    var undoTitle: String {
        switch self {
        case .title: String(localized: "Change Title", table: "Inspector")
        case .subject: String(localized: "Change Headline", table: "Inspector")
        case .authors: String(localized: "Change Creator", table: "Inspector")
        case .copyright: String(localized: "Change Copyright", table: "Inspector")
        case .software: String(localized: "Change Software", table: "Inspector")
        case .comment: String(localized: "Change Caption", table: "Inspector")
        }
    }
}

struct DetailsSection: View {
    @ObservedObject var model: InspectorModel
    @Environment(\.timeZone) private var zone

    var body: some View {
        if case .facts(let url, let info) = model.content {
            VStack(alignment: .leading, spacing: 6) {
                Text("Details", tableName: "Inspector").font(.headline)
                ForEach(MetadataText.allCases, id: \.self) { field in
                    let shown = info.text[field] ?? ""
                    InspectorEditRow(label: field.label) {
                        InspectorField(label: field.label, shown: shown, prompt: field.prompt, axis: field == .comment ? .vertical : .horizontal, commits: model.commitsTyping) { [model] text in
                            model.commit(text, field: field, shown: shown, in: url)
                        }
                        .inspectorEditable(model.canWrite(.xmp))
                    }
                }
                if let taken = info.dateTaken, let date = DateEdit.date(from: taken) {
                    let label = String(localized: "Date Captured", table: "Inspector")
                    InspectorEditRow(label: label) {
                        InspectorDatePicker(label: label, date: date) { [model] picked in
                            model.setDateCaptured(picked, shown: taken, in: url)
                        }
                        .environment(\.timeZone, .gmt)
                        .environment(\.calendar, DateEdit.wallClock)
                        .inspectorEditable(model.canWrite(.exif))
                    }
                } else if info.writes.contains(.exif) {
                    let label = String(localized: "Date Captured", table: "Inspector")
                    InspectorEditRow(label: label) {
                        InspectorDateAdd(
                            label: label, prompt: String(localized: "Add Date & Time", table: "Inspector"),
                            seed: DateEdit.seed(from: info.created ?? Date(), in: zone)
                        ) { [model] picked in
                            model.addDateCaptured(picked, in: url)
                        }
                        .environment(\.timeZone, .gmt)
                        .environment(\.calendar, DateEdit.wallClock)
                        .inspectorEditable(model.canWrite(.exif))
                    }
                }
            }
            .id(url)
        }
    }
}

struct RemoveMetadataButton: View {
    @ObservedObject var model: InspectorModel

    var body: some View {
        Button {
            if let url = model.content.url { model.removeMetadata(for: url) }
        } label: {
            Text("Remove Metadata…", tableName: "Inspector")
        }
        .disabled(!model.canWrite(.removeAll))
    }
}

extension NSAlert {
    convenience init(removingMetadataFrom file: URL, keepingLocation: Bool = false) {
        self.init()
        alertStyle = .warning
        messageText = String(localized: "Remove all metadata from “\(file.lastPathComponent)”?", table: "Inspector")
        informativeText = keepingLocation
            ? String(localized: "The rating, title and caption are removed. The image itself stays the same. This action can’t be undone.", table: "Inspector")
            : String(
                localized: "The rating, location, camera details, title and caption are removed. The image itself stays the same. This action can’t be undone.",
                table: "Inspector")
        addButton(withTitle: String(localized: "Remove", table: "Inspector")).hasDestructiveAction = true
        addButton(withTitle: String(localized: "Cancel", table: "Inspector")).keyEquivalent = "\u{1b}"
    }
}
