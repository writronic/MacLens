// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MacLensInterface",
    platforms: [.macOS(.v13)],
    products: [.library(name: "MacLensInterface", targets: ["MacLensInterface"])],
    targets: [
        .target(
            name: "MacLensInterface",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .enableUpcomingFeature("MemberImportVisibility"),
                .enableUpcomingFeature("InferIsolatedConformances"),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .treatAllWarnings(as: .error),
            ]
        )
    ]
)
