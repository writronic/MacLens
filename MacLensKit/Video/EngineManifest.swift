import Foundation
import MacLensInterface

struct EngineStop: Error, Equatable {
    let failure: VideoEngineFailure

    init(_ failure: VideoEngineFailure) {
        self.failure = failure
    }
}

struct EngineManifest: Decodable, Equatable, Sendable {
    let schema: Int
    let version: String
    let build: Int
    let api: Int
    let file: String
    let size: Int64
    let sha256: String
    let installedSize: Int64
    let minimumMacOS: String
    let upstream: String?
    let libvlc: String?

    static func read(_ data: Data, on system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) throws(EngineStop) -> EngineManifest {
        guard let manifest = try? JSONDecoder().decode(EngineManifest.self, from: data),
              manifest.schema == 1, manifest.api == 1,
              (try? FileOperations.checked(manifest.file)) != nil, manifest.hasUsableSizes, manifest.sha256.count == 64,
              let minimum = manifest.minimum
        else { throw EngineStop(.unreadableManifest) }
        guard (system.majorVersion, system.minorVersion, system.patchVersion) >= minimum else { throw EngineStop(.needsNewerMacOS) }
        return manifest
    }

    private var hasUsableSizes: Bool {
        size > 0 && installedSize > 0 && !size.addingReportingOverflow(installedSize).overflow
    }

    private var minimum: (Int, Int, Int)? {
        let parts = minimumMacOS.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(parts.count), !parts.contains(nil) else { return nil }
        let numbers = parts.compactMap(\.self) + [0, 0]
        return (numbers[0], numbers[1], numbers[2])
    }
}
