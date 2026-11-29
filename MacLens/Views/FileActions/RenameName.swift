import Foundation

nonisolated enum RenameName {
    static func baseRange(of name: String) -> NSRange {
        let base = parts(of: name)?.base ?? name[...]
        return NSRange(base.startIndex..<base.endIndex, in: name)
    }

    static func addsLeadingDot(_ new: String, to old: String) -> Bool { new.hasPrefix(".") && !old.hasPrefix(".") }

    static func changedExtension(from old: String, to new: String) -> (old: String, new: String)? {
        guard let before = parts(of: old)?.ext, let after = parts(of: new)?.ext, !before.isEmpty, !after.isEmpty,
              before.lowercased() != after.lowercased() else { return nil }
        return ("." + before, "." + after)
    }

    static func keepingExtension(of old: String, in new: String) -> String {
        guard let ext = parts(of: old)?.ext, !ext.isEmpty else { return new }
        return String(parts(of: new)?.base ?? new[...]) + "." + ext
    }

    private static func parts(of name: String) -> (base: Substring, ext: Substring)? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        return (name[..<dot], name[name.index(after: dot)...])
    }
}
