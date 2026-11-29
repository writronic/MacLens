import Foundation
import MacLensInterface

nonisolated enum DateEdit {
    enum FileDate: CaseIterable {
        case created, modified, accessed

        var label: String {
            switch self {
            case .created: String(localized: "Creation date", table: "Inspector")
            case .modified: String(localized: "Modification date", table: "Inspector")
            case .accessed: String(localized: "Date Last Opened", table: "Inspector")
            }
        }

        var undoTitle: String {
            switch self {
            case .created: String(localized: "Change Creation Date", table: "Inspector")
            case .modified: String(localized: "Change Modification Date", table: "Inspector")
            case .accessed: String(localized: "Change Date Last Opened", table: "Inspector")
            }
        }

        func date(in info: PictureInfo) -> Date? {
            switch self {
            case .created: info.created
            case .modified: info.modified
            case .accessed: info.accessed
            }
        }

        func change(_ date: Date) -> MetadataChange {
            switch self {
            case .created: .created(date)
            case .modified: .modified(date)
            case .accessed: .accessed(date)
            }
        }
    }

    static var wallClock: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    static func date(from components: DateComponents) -> Date? { wallClock.date(from: components) }

    static func components(of picked: Date, second: Int?) -> DateComponents {
        let part = wallClock.dateComponents([.year, .month, .day, .hour, .minute], from: picked)
        return DateComponents(year: part.year, month: part.month, day: part.day, hour: part.hour, minute: part.minute, second: second ?? 0)
    }

    static func keepingSeconds(of shown: Date, in picked: Date) -> Date {
        let minute = (picked.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60
        let time = shown.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: minute + (time - (time / 60).rounded(.down) * 60))
    }

    static func seed(from created: Date, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return date(from: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: created)) ?? created
    }
}
