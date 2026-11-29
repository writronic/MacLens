// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CArchive",
    platforms: [.macOS(.v13)],
    products: [.library(name: "CArchive", targets: ["CArchive"])],
    targets: [.systemLibrary(name: "CArchive", path: "Sources/CArchive")]
)
