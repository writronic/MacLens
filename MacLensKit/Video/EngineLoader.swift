import Foundation
import MacLensInterface

struct LoadedEngine: @unchecked Sendable {
    let api: any VideoEngineAPI
}

struct EngineLoader: Sendable {
    var verify: @Sendable (URL) async -> Bool = { await EngineVerifier.verify($0) }
    var principal: @Sendable (URL) throws -> AnyClass? = { url in
        guard let bundle = Bundle(url: url) else { throw EngineStop(.cannotLoad) }
        try bundle.loadAndReturnError()
        return bundle.principalClass
    }

    @concurrent
    func engine(at bundle: URL) async throws(EngineStop) -> LoadedEngine {
        guard await verify(bundle) else { throw EngineStop(.notVerified) }
        guard let found = try? principal(bundle), found.conforms(to: VideoEngineAPI.self), let engine = found as? VideoEngineAPI.Type else {
            throw EngineStop(.cannotLoad)
        }
        return LoadedEngine(api: engine.init())
    }
}
