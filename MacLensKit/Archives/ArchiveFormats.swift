import UniformTypeIdentifiers

public enum ArchiveFormats {
    static let extensions = [
        "zip", "cbz", "rar", "cbr", "7z", "7zip", "cb7", "tar", "cbt", "gz",
        "gzip", "tgz", "bz2", "bzip2", "tbz", "tbz2", "xz", "txz", "iso", "cab",
    ]

    public static let types: [UTType] = extensions.compactMap { UTType(filenameExtension: $0) }
}
