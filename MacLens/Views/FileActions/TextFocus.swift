import AppKit

enum TextFocus {
    static func isEditing(_ window: NSWindow?) -> Bool { window?.firstResponder is NSText }
}
