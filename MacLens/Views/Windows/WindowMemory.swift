import CoreGraphics
import Foundation

nonisolated enum WindowMemory {
    static func restored(_ saved: String, screens: [CGRect]) -> CGRect? {
        let frame = NSRectFromString(saved)
        guard frame.width > 0, frame.height > 0 else { return nil }
        return screens.contains { $0.contains(frame) } ? frame : nil
    }
}
