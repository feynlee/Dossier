import Foundation
import Security

/// The values AutoFill offers in other apps, kept in the Keychain that Dossier shares with its AutoFill
/// extension (and with nothing else). Every value stays sealed exactly as in the vault: ordinary ones need
/// the vault key, numbers need Face ID. Dossier refreshes the list whenever your documents change.
nonisolated enum AutoFillStore {
    struct Snapshot: Codable, Sendable {
        var entries: [FormEntry]
        var updated: Date
    }

    /// The other people whose forms you can fill in Safari, each with their own values, sealed in the same way. It's
    /// here only while you share their details (`SafariSharing.sharesFamily`), and apart from your own values: AutoFill
    /// in other apps reads only those.
    struct Family: Codable, Sendable {
        struct Person: Codable, Sendable {
            var name: String
            var entries: [FormEntry]
        }

        /// Your first name, to choose yourself by.
        var owner: String
        var people: [Person]
    }

    private static let service = "liziyue.Dossier.autofill"
    private static let familyService = "liziyue.Dossier.autofill.family"
    private static let account = "catalog"

    static func save(_ entries: [FormEntry]) { write(Snapshot(entries: entries, updated: .now), to: service) }
    static func load() -> Snapshot? { read(service) }

    /// Nil removes it.
    static func save(_ family: Family?) {
        if let family { write(family, to: familyService) } else { remove(familyService) }
    }

    static func loadFamily() -> Family? { read(familyService) }

    static func clear() {
        remove(service)
        remove(familyService)
    }

    // MARK: Keychain

    private static func query(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private static func write(_ value: some Encodable, to service: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        if SecItemUpdate(query(service) as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query(service).merging(attributes) { $1 } as CFDictionary, nil)
        }
    }

    private static func read<Value: Decodable>(_ service: String) -> Value? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query(service).merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private static func remove(_ service: String) {
        SecItemDelete(query(service) as CFDictionary)
    }
}
