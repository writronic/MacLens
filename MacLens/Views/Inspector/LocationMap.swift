import AppKit
import CoreLocation
import MapKit
import SwiftUI

@MainActor
final class LocationMap: NSObject, MKMapViewDelegate {
    static let metres: CLLocationDistance = 1000

    private let make: @MainActor () -> MKMapView
    private let pin = MKPointAnnotation()
    private var shown: SIMD2<Double>?

    private(set) lazy var view: MKMapView = {
        let map = make()
        map.delegate = self
        return map
    }()

    init(make: @escaping @MainActor () -> MKMapView) {
        self.make = make
    }

    static func live() -> MKMapView {
        let map = MKMapView(frame: NSRect(x: 0, y: 0, width: 288, height: 160))
        map.isScrollEnabled = false
        map.isZoomEnabled = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsZoomControls = false
        map.showsPitchControl = false
        return map
    }

    func show(_ coordinate: CLLocationCoordinate2D) {
        let map = view
        let target = SIMD2(coordinate.latitude, coordinate.longitude)
        guard shown != target else { return }
        if shown == nil { map.addAnnotation(pin) }
        shown = target
        pin.coordinate = coordinate
        map.setRegion(MKCoordinateRegion(center: coordinate, latitudinalMeters: Self.metres, longitudinalMeters: Self.metres), animated: false)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        let pinView = MKAnnotationView(annotation: annotation, reuseIdentifier: nil)
        pinView.image = Self.pinImage
        pinView.canShowCallout = false
        return pinView
    }

    private static let pinImage: NSImage? = {
        let look = NSImage.SymbolConfiguration(pointSize: 26, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.systemRed, .white]))
        return NSImage(systemSymbolName: "mappin.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(look)
    }()
}

struct LocationMapView: NSViewRepresentable {
    let map: LocationMap
    let coordinate: CLLocationCoordinate2D
    let label: String
    let value: String

    func makeNSView(context: Context) -> NSView {
        let box = NSView()
        box.setAccessibilityElement(true)
        box.setAccessibilityRole(.image)
        box.setAccessibilityChildren([])
        hold(in: box)
        return box
    }

    func updateNSView(_ box: NSView, context: Context) {
        hold(in: box)
    }

    private func hold(in box: NSView) {
        box.setAccessibilityLabel(label)
        box.setAccessibilityValue(value)
        map.show(coordinate)
        let view = map.view
        guard view.superview !== box else { return }
        view.frame = box.bounds
        view.autoresizingMask = [.width, .height]
        box.addSubview(view)
    }
}
