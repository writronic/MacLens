import CoreFoundation
import Foundation

nonisolated struct Option<Value: Sendable>: Sendable {
    let key: String
    let fallback: Value
    let accepts: @Sendable (Value) -> Bool

    init(_ key: String, _ fallback: Value, accepts: @escaping @Sendable (Value) -> Bool = { _ in true }) {
        self.key = key
        self.fallback = fallback
        self.accepts = accepts
    }

    func read(_ defaults: UserDefaults) -> Value {
        guard let raw = defaults.object(forKey: key), Self.kindMatches(raw), let value = raw as? Value else { return fallback }
        return checked(value)
    }

    func checked(_ value: Value) -> Value {
        accepts(value) ? value : fallback
    }

    private static func kindMatches(_ raw: Any) -> Bool {
        guard let number = raw as? NSNumber else { return true }
        return (CFGetTypeID(number) == CFBooleanGetTypeID()) == (Value.self == Bool.self)
    }
}

extension Option where Value == Double {
    nonisolated init(_ key: String, _ fallback: Double, in range: ClosedRange<Double>) {
        self.init(key, fallback, accepts: { range.contains($0) })
    }
}

extension Option where Value: RawRepresentable, Value.RawValue == String {
    func read(_ defaults: UserDefaults) -> Value {
        guard let raw = defaults.string(forKey: key), let value = Value(rawValue: raw) else { return fallback }
        return checked(value)
    }
}
