import Foundation

// The parts of Safari's extension host that the native handler names. See LocalAuthentication.swift.

public let SFExtensionMessageKey = "message"
public final class NSExtensionItem { public init() {}; public var userInfo: [AnyHashable: Any]? }
public final class NSExtensionContext {
    public var inputItems: [Any] = []
    public init() {}
    public func completeRequest(returningItems items: [Any]?, completionHandler: ((Bool) -> Void)?) {}
}
public protocol NSExtensionRequestHandling { nonisolated func beginRequest(with context: NSExtensionContext) }
