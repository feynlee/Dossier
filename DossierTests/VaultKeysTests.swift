import CryptoKit
import Foundation
import Testing
@testable import Dossier

/// The standard key in memory.
struct VaultKeysTests {
    @Test func valuesOpenBeforeAndAfterTheKeyLeavesMemory() throws {
        let keys = VaultKeys()
        let sealer = Sealer(keys: keys)
        keys.keepCachedKeys()
        let sealed = try sealer.seal("Mei", sensitive: false)
        #expect(try sealer.open(sealed) == "Mei")
        keys.forgetCachedKeys()
        #expect(try sealer.open(sealed) == "Mei", "read from the Keychain again")
        #expect(try keys.keepingStandardKey { try sealer.open(sealed) } == "Mei")
        #expect(try Sealer(keys: VaultKeys()).open(sealed) == "Mei", "every reader gets the same key")
    }

    @Test func threadsAskingAtOnceGetOneKey() async throws {
        let keys = VaultKeys()
        keys.keepCachedKeys()
        let found = await withTaskGroup(of: Data?.self) { group in
            for _ in 0..<16 { group.addTask { try? keys.standardKey().withUnsafeBytes { Data($0) } } }
            return await group.reduce(into: Set<Data?>()) { $0.insert($1) }
        }
        #expect(found.count == 1)
        #expect(!found.contains(nil))
    }
}
