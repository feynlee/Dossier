import Foundation

/// A field's value for a screen: open, or a number that stays sealed until a view draws it (`NumberReader`).
/// What the screens hold can then stay in memory without any number in it.
nonisolated enum FieldValue: Hashable, Sendable {
    case text(String)
    case number(SealedNumber)

    /// Nil when an ordinary value can't be opened.
    @MainActor
    init?(_ fact: Fact) {
        if fact.isSensitive {
            self = .number(SealedNumber(sealed: fact.sealedValue, hint: fact.sealedHint))
        } else if let text = VaultReader.value(of: fact) {
            self = .text(text)
        } else {
            return nil
        }
    }
}

nonisolated struct SealedNumber: Hashable, Sendable {
    let sealed: Data
    /// Its last four characters, sealed with the ordinary key. Nil for a number you entered yourself.
    let hint: Data?
}
