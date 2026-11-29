import Foundation
import Security

enum EngineVerifier {
    static let requirement = #"anchor apple generic and certificate leaf[subject.OU] = "SP495GG2KZ" and identifier "com.writronic.maclens.videoengine""#

    @concurrent
    static func verify(_ bundle: URL, against text: String = requirement) async -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement
        else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidityWithErrors(code, flags, requirement, nil) == errSecSuccess
    }
}
