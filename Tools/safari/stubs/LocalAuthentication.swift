import Foundation

// Stands in for Apple's framework on Linux, so the extension's own Swift code can run there. The person's
// answer to Face ID comes from `LAContext.answer`, and every prompt is counted.

public enum LAPolicy: Sendable { case deviceOwnerAuthentication, deviceOwnerAuthenticationWithBiometrics }

public struct LAError: Error, LocalizedError {
    public enum Code: Int, Sendable { case authenticationFailed = -1, userCancel = -2, systemCancel = -4, appCancel = -9, notInteractive = -1004 }
    public var code: Code
    public init(_ code: Code) { self.code = code }
    public var errorDescription: String? { "Face ID error \(code.rawValue)" }
}

public final class LAContext: @unchecked Sendable {
    /// What the person does at the next prompts: pass, cancel or fail.
    nonisolated(unsafe) public static var answer = "pass"
    nonisolated(unsafe) public static var prompts: [String] = []

    public var interactionNotAllowed = false
    public var localizedCancelTitle: String?
    public var touchIDAuthenticationAllowableReuseDuration = 0.0
    public private(set) var hasPassed = false
    public private(set) var isInvalid = false

    public init() {}
    public func canEvaluatePolicy(_ policy: LAPolicy, error: inout NSError?) -> Bool { true }
    public func evaluatePolicy(_ policy: LAPolicy, localizedReason: String) async throws {
        if interactionNotAllowed && !hasPassed { throw LAError(.notInteractive) }
        Self.prompts.append(localizedReason)
        switch Self.answer {
        case "pass": hasPassed = true
        case "cancel": throw LAError(.userCancel)
        default: throw LAError(.authenticationFailed)
        }
    }
    public func invalidate() { isInvalid = true; hasPassed = false }
}
