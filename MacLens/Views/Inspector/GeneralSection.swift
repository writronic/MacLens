import MacLensInterface
import SwiftUI

struct GeneralSection: View {
    @ObservedObject var model: InspectorModel

    static func rows(url: URL, info: PictureInfo, locale: Locale, place: URL? = nil) -> [InspectorRow] {
        var rows = [
            InspectorRow(label: String(localized: "File name", table: "Inspector"), value: url.lastPathComponent, control: .name),
            InspectorRow(label: String(localized: "Document type", table: "Inspector"), value: InspectorFormat.documentType(info.typeIdentifier)),
            InspectorRow(label: String(localized: "Where", table: "Inspector"), value: (place ?? url.deletingLastPathComponent()).path(percentEncoded: false), control: .place),
            InspectorRow(label: String(localized: "File size", table: "Inspector"), value: InspectorFormat.fileSize(info.fileSize, locale: locale)),
        ]
        for field in DateEdit.FileDate.allCases {
            if let date = field.date(in: info) {
                rows.append(InspectorRow(label: field.label, value: InspectorFormat.date(date, locale: locale), fileDate: field))
            }
        }
        let pixels = info.pixelSize
        let ratio = InspectorFormat.aspectRatio(pixels, locale: locale)
        if let ratio {
            rows += [
                InspectorRow(label: String(localized: "Image size", table: "Inspector"), value: InspectorFormat.imageSize(pixels, locale: locale)),
                InspectorRow(label: String(localized: "Megapixels", table: "Inspector"), value: InspectorFormat.megapixelsText(pixels, locale: locale)),
                InspectorRow(label: String(localized: "Aspect ratio", table: "Inspector"), value: ratio),
            ]
        }
        if ratio != nil {
            rows += [
                InspectorRow(label: String(localized: "Image DPI", table: "Inspector"), value: InspectorFormat.dpiText(info.dpi, locale: locale)),
                InspectorRow(
                    label: String(localized: "Print size", table: "Inspector"),
                    value: InspectorFormat.printSizeText(pixels: pixels, dpi: info.dpi, locale: locale)
                ),
            ]
        }
        if let colorModel = info.colorModel {
            rows.append(InspectorRow(label: String(localized: "Color model", table: "Inspector"), value: colorModel))
        }
        if let profile = info.profileName {
            rows.append(InspectorRow(label: String(localized: "ColorSync profile", table: "Inspector"), value: profile))
        }
        if let depth = info.bitDepth {
            rows.append(InspectorRow(label: String(localized: "Depth", table: "Inspector"), value: depth.formatted(.number.locale(locale))))
        }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("General", tableName: "Inspector").font(.headline)
            ForEach(model.rows) { row in
                InspectorRowView(row: row, model: model)
            }
            if let edit = model.shownEdit {
                InspectorEditActionsRow(edit: edit, actions: model.actions)
            }
        }
    }
}

struct InspectorRowView: View {
    let row: InspectorRow
    let model: InspectorModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.title)
                .foregroundStyle(.secondary)
                .frame(width: 112, alignment: .trailing)
            value.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .contextMenu {
            Button { model.copy(row) } label: { Text("Copy", tableName: "Inspector") }
            Button { model.copyAll() } label: { Text("Copy All", tableName: "Inspector") }
        }
    }

    @ViewBuilder
    private var value: some View {
        if let field = row.fileDate, case .facts(let url, let info) = model.content, let date = field.date(in: info) {
            InspectorDatePicker(label: field.label, date: date) { [model] picked in
                model.setDate(picked, of: field, shown: date, in: url)
            }
            .inspectorEditable(model.canWrite([]))
        } else if row.control == .name {
            NameField(model: model, label: row.label)
        } else if row.control == .place {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.value)
                Button { model.move() } label: { Text("Move To…", tableName: "FileActions") }
                    .disabled(!model.canRenameOrMove)
            }
        } else {
            Text(row.value)
        }
    }
}
