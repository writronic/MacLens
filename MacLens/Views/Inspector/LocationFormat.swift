import CoreLocation
import Foundation
import MacLensInterface

nonisolated enum LocationFormat {
    static func coordinate(_ location: PictureLocation) -> CLLocationCoordinate2D? {
        let coordinate = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    static func latitude(_ value: Double, locale: Locale, bundle: Bundle = .main) -> String {
        let degrees = degrees(value, locale)
        if value < 0 { return String(localized: "\(degrees)° S", table: "Inspector", bundle: bundle) }
        return String(localized: "\(degrees)° N", table: "Inspector", bundle: bundle)
    }

    static func longitude(_ value: Double, locale: Locale, bundle: Bundle = .main) -> String {
        let degrees = degrees(value, locale)
        if value < 0 { return String(localized: "\(degrees)° W", table: "Inspector", bundle: bundle) }
        return String(localized: "\(degrees)° E", table: "Inspector", bundle: bundle)
    }

    static func altitude(_ metres: Double?, locale: Locale, bundle: Bundle = .main) -> String? {
        guard let metres, metres.magnitude < 1e9 else { return nil }
        let whole = Int(metres.rounded())
        let text = whole.magnitude.formatted(.number.locale(locale))
        if whole < 0 { return String(localized: "\(text) m below sea level", table: "Inspector", bundle: bundle) }
        return String(localized: "\(text) m above sea level", table: "Inspector", bundle: bundle)
    }

    private static func degrees(_ value: Double, _ locale: Locale) -> String {
        value.magnitude.formatted(.number.precision(.fractionLength(4)).locale(locale))
    }
}
