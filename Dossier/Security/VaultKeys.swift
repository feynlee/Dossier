import CryptoKit
import Foundation
import LocalAuthentication
import Security
import os

/// Holds the two vault keys, both of which stay in this device's Keychain and never sync:
/// - a 256-bit AES key for ordinary facts, readable whenever the device is unlocked;
/// - a P-256 key in the Secure Enclave for sensitive facts. Anyone can encrypt to its public key, so imports
///   need no prompt, but decrypting needs Face ID with the currently enrolled faces.
nonisolated final class VaultKeys: Sendable {
    enum KeyError: LocalizedError {
        case keychain(OSStatus)
        case secureEnclave(String)
        case decryptionFailed

        var errorDescription: String? {
            switch self {
            case .keychain(let status): "The Keychain returned error \(status)."
            case .secureEnclave(let message): message
            case .decryptionFailed: "This value can’t be opened. If you re-enrolled Face ID, re-read your documents in Settings."
            }
        }
    }

    static let shared = VaultKeys()

    /// The Keychain refuses the standard key, as it does while the iPhone is locked. For tests.
    private let isRefused: Bool

    init(isRefused: Bool = false) { self.isRefused = isRefused }

    private let service = "liziyue.Dossier.vault"
    private let standardAccount = "standard-key"
    private let sensitiveTag = Data("liziyue.Dossier.sensitive-key".utf8)
    private let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorVariableIVX963SHA256AESGCM

    // MARK: Standard key

    /// The standard key, while it may stay in memory. The Keychain takes about a millisecond to read it, and
    /// one screen can open hundreds of values.
    private nonisolated struct KeptKey {
        var key: SymmetricKey?
        /// Dossier is on screen. The extensions never set this: they read the key for each value.
        var isAppOpen = false
        /// Reads of the whole vault that keep the key until they end.
        var longReads = 0

        var mayStay: Bool { isAppOpen || longReads > 0 }
    }

    private let kept = OSAllocatedUnfairLock(uncheckedState: KeptKey())

    func standardKey() throws -> SymmetricKey {
        guard !isRefused else { throw KeyError.keychain(errSecInteractionNotAllowed) }
        // The lock also stops two threads from each creating a key.
        return try kept.withLockUnchecked { kept in
            if let key = kept.key { return key }
            let key = try readStandardKey().map { SymmetricKey(data: $0) } ?? createStandardKey()
            if kept.mayStay { kept.key = key }
            return key
        }
    }

    /// Dossier came to the front: from now on the standard key stays in memory after its first use.
    /// The key for sensitive values never leaves the Secure Enclave.
    func keepCachedKeys() {
        kept.withLockUnchecked { $0.isAppOpen = true }
    }

    /// Drops the standard key from memory. The app calls this when it leaves the screen and when the iPhone
    /// locks. The next value that opens reads the key from the Keychain again, which a locked iPhone refuses.
    func forgetCachedKeys() {
        kept.withLockUnchecked { kept in
            kept.isAppOpen = false
            kept.key = nil
        }
    }

    /// Keeps the standard key for one read of many values, also when Dossier is not on screen (Siri).
    func keepingStandardKey<T>(_ read: () throws -> T) rethrows -> T {
        kept.withLockUnchecked { $0.longReads += 1 }
        defer {
            kept.withLockUnchecked { kept in
                kept.longReads -= 1
                if !kept.mayStay { kept.key = nil }
            }
        }
        return try read()
    }

    private func createStandardKey() throws -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: standardAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        // An extension created the key a moment ago: use that one.
        if status == errSecDuplicateItem, let data = try readStandardKey() { return SymmetricKey(data: data) }
        guard status == errSecSuccess else { throw KeyError.keychain(status) }
        return key
    }

    private func readStandardKey() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: standardAccount,
            kSecReturnData as String: true,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeyError.keychain(status) }
        return result as? Data
    }

    // MARK: Sensitive key

    /// Encrypts to the sensitive key's public half. Never prompts.
    func sealSensitive(_ plaintext: Data) throws -> Data {
        let privateKey = try sensitivePrivateKey(context: nil, createIfMissing: true)
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else { throw KeyError.secureEnclave("The vault key has no public key.") }
        var error: Unmanaged<CFError>?
        guard let sealed = SecKeyCreateEncryptedData(publicKey, algorithm, plaintext as CFData, &error) as Data? else {
            throw KeyError.secureEnclave(error?.takeRetainedValue().localizedDescription ?? "Encryption failed.")
        }
        return sealed
    }

    /// Decrypts with the private half. Pass an `LAContext` that has already passed Face ID so the Secure
    /// Enclave doesn't prompt a second time.
    func openSensitive(_ sealed: Data, context: LAContext) throws -> Data {
        let privateKey = try sensitivePrivateKey(context: context, createIfMissing: false)
        var error: Unmanaged<CFError>?
        guard let plaintext = SecKeyCreateDecryptedData(privateKey, algorithm, sealed as CFData, &error) as Data? else {
            throw KeyError.decryptionFailed
        }
        return plaintext
    }

    private func sensitivePrivateKey(context: LAContext?, createIfMissing: Bool) throws -> SecKey {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: sensitiveTag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnRef as String: true,
        ]
        if let context { query[kSecUseAuthenticationContext as String] = context }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let result { return result as! SecKey }
        guard status == errSecItemNotFound, createIfMissing else { throw KeyError.keychain(status) }
        return try createSensitiveKey()
    }

    private func createSensitiveKey() throws -> SecKey {
        var attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
        ]
        var privateAttributes: [String: Any] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: sensitiveTag,
        ]
        #if targetEnvironment(simulator)
        // The Simulator has no Secure Enclave. Use a software key; the app still requires Face ID before
        // it asks for a decryption, but the Keychain itself doesn't enforce it here.
        privateAttributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #else
        var acError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            [.privateKeyUsage, .biometryCurrentSet],
            &acError
        ) else {
            throw KeyError.secureEnclave(acError?.takeRetainedValue().localizedDescription ?? "Access control failed.")
        }
        attributes[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
        privateAttributes[kSecAttrAccessControl as String] = access
        #endif
        attributes[kSecPrivateKeyAttrs as String] = privateAttributes

        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw KeyError.secureEnclave(error?.takeRetainedValue().localizedDescription ?? "The vault key couldn’t be created.")
        }
        return key
    }

    // MARK: Reset

    /// Deletes both keys, which makes every sealed value unreadable. Used by "Delete all extracted data".
    func destroyAll() {
        kept.withLockUnchecked { kept in
            kept.key = nil
            SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
            SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: sensitiveTag] as CFDictionary)
        }
    }
}
