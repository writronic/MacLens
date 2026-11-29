import Foundation
import MacLensInterface

enum Base64Picture {
    static func bytes(_ text: Data) throws -> Data {
        var body = Substring(String(decoding: text, as: UTF8.self)).drop { $0.isWhitespace }
        if body.hasPrefix("data:"), let comma = body.firstIndex(of: ",") {
            body = body[body.index(after: comma)...]
        }
        guard let decoded = Data(base64Encoded: String(body), options: .ignoreUnknownCharacters), !decoded.isEmpty else {
            throw MacLensError.damaged
        }
        return decoded
    }
}
