import AppKit
import CoreLocation
import MacLensInterface
import MapKit
import SwiftUI

struct LocationSection: View {
    @ObservedObject var model: InspectorModel

    static func rows(for location: PictureLocation, locale: Locale) -> [InspectorRow] {
        var rows = [
            InspectorRow(label: String(localized: "Latitude", table: "Inspector"), value: LocationFormat.latitude(location.latitude, locale: locale)),
            InspectorRow(label: String(localized: "Longitude", table: "Inspector"), value: LocationFormat.longitude(location.longitude, locale: locale)),
        ]
        if let altitude = LocationFormat.altitude(location.altitude, locale: locale) {
            rows.append(InspectorRow(label: String(localized: "Altitude", table: "Inspector"), value: altitude))
        }
        return rows
    }

    var body: some View {
        if case .facts(let url, let info) = model.content, let location = info.location, let coordinate = LocationFormat.coordinate(location) {
            let rows = Self.rows(for: location, locale: model.locale)
            VStack(alignment: .leading, spacing: 6) {
                Text("Location", tableName: "Inspector").font(.headline)
                LocationMapView(
                    map: model.locationMap, coordinate: coordinate, label: String(localized: "Location", table: "Inspector"),
                    value: rows.prefix(2).map(\.value).joined(separator: ", ")
                )
                .frame(height: 160)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary, lineWidth: 1))
                ForEach(rows) { InspectorRowView(row: $0, model: model) }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { buttons(url, coordinate) }
                    VStack(alignment: .leading, spacing: 8) { buttons(url, coordinate) }
                }
            }
        }
    }

    @ViewBuilder
    private func buttons(_ url: URL, _ coordinate: CLLocationCoordinate2D) -> some View {
        Button {
            model.openInMaps(Availability.mapItem(at: coordinate, name: url.lastPathComponent))
        } label: {
            Text("Show in Maps", tableName: "Inspector")
        }
        Button {
            model.removeLocation(for: url)
        } label: {
            Text("Remove Location Info", tableName: "Inspector")
        }
        .inspectorEditable(model.canWrite(.removeLocation))
    }
}

extension NSAlert {
    convenience init(removingLocationFrom file: URL) {
        self.init()
        alertStyle = .warning
        messageText = String(localized: "Remove the location from “\(file.lastPathComponent)”?", table: "Inspector")
        informativeText = String(localized: "This action can’t be undone.", table: "Inspector")
        addButton(withTitle: String(localized: "Remove", table: "Inspector")).hasDestructiveAction = true
        addButton(withTitle: String(localized: "Cancel", table: "Inspector")).keyEquivalent = "\u{1b}"
    }
}
