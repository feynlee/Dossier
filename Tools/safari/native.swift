import Foundation
import LocalAuthentication

// Runs the extension's real native code (SafariWebExtensionHandler and the form matcher) outside iOS, for
// check.mjs: one JSON message per line in, one JSON reply per line out. The vault, the Keychain and Face ID
// are stand-ins with made-up values; everything else is the code that ships.

/// "Sealed" values are the text with a mark in front, so a value that leaks without being opened shows it.
nonisolated struct Sealer: Sendable {
    static let shared = Sealer()
    struct Locked: Error {}
    func seal(_ value: String, sensitive: Bool) throws -> Data { Data(((sensitive ? "gated:" : "sealed:") + value).utf8) }
    func open(_ sealed: Data) throws -> String {
        let text = String(decoding: sealed, as: UTF8.self)
        guard text.hasPrefix("sealed:") else { throw Locked() }
        return String(text.dropFirst(7))
    }
    func openSensitive(_ sealed: Data, context: LAContext) throws -> String {
        let text = String(decoding: sealed, as: UTF8.self)
        guard text.hasPrefix("gated:"), context.hasPassed, !context.isInvalid else { throw Locked() }
        return String(text.dropFirst(6))
    }
}

enum Authenticator {
    static func authenticate(reason: String, fresh: Bool = false) async throws -> LAContext {
        let context = LAContext()
        try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        return context
    }
}

nonisolated enum AutoFillStore {
    struct Snapshot: Sendable { var entries: [FormEntry]; var updated: Date }
    struct Family: Sendable {
        struct Person: Sendable { var name: String; var entries: [FormEntry] }
        var owner: String
        var people: [Person]
    }
    nonisolated(unsafe) static var snapshot: Snapshot?
    nonisolated(unsafe) static var family: Family?
    static func load() -> Snapshot? { snapshot }
    static func loadFamily() -> Family? { family }
}

@main
struct Native {
    static func main() async {
        AutoFillStore.snapshot = .init(entries: try! SamplePerson.entries(), updated: .now)
        AutoFillStore.family = .init(owner: "Anna", people: [.init(name: "Jon", entries: try! SamplePerson.spouse())])
        SafariSharing.shared = Set(SafariSharing.Kind.allCases)
        SafariSharing.sharesFamily = false
        while let line = readLine() {
            guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
            let reply = message["test"] == nil ? await SafariWebExtensionHandler.handle(message) : test(message)
            let data = try! JSONSerialization.data(withJSONObject: reply)
            print(String(decoding: data, as: UTF8.self))
            fflush(nil)
        }
    }

    /// What the tests set and look at from outside: `{test: {...}}`.
    static func test(_ message: [String: Any]) -> [String: Any] {
        let set = message["test"] as? [String: Any] ?? [:]
        if let answer = set["faceID"] as? String { LAContext.answer = answer }
        if set["clearPrompts"] != nil { LAContext.prompts = [] }
        if let isShared = set["family"] as? Bool { SafariSharing.sharesFamily = isShared }
        if let kinds = set["shared"] as? [String] { SafariSharing.shared = Set(kinds.compactMap(SafariSharing.Kind.init(rawValue:))) }
        return ["prompts": LAContext.prompts]
    }
}
