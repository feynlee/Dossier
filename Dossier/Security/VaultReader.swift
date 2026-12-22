import Foundation
import Observation
import LocalAuthentication
import UIKit
import UniformTypeIdentifiers

/// Reads sealed values back for display. Values that are open already come from memory (see `OpenedValues`).
enum VaultReader {
    private(set) static var opened = OpenedValues()
    /// The ordinary values of every document, ready to search. Only while you search.
    private(set) static var searchText: SearchText?
    /// The facts that Siri and your questions use, put together from the ordinary values of every document.
    private(set) static var knowledge: KnowledgeSnapshot.Kept?

    // MARK: Ordinary values

    /// The value of a non-sensitive fact.
    static func value(of fact: Fact) -> String? {
        guard !fact.isSensitive else { return nil }
        return open(fact.sealedValue)
    }

    /// Opens an ordinary value with the vault key.
    static func open(_ sealed: Data) -> String? {
        if let value = opened.ordinary[sealed] { return value }
        guard let value = try? Sealer.shared.open(sealed) else { return nil }
        opened.keep(value, for: sealed)
        return value
    }

    /// `•••• •• 4821` for a sensitive fact, readable without Face ID.
    static func masked(_ fact: Fact) -> String { masked(hint: fact.sealedHint) }

    static func masked(hint: Data?) -> String { "•••• •• \(hint.flatMap { open($0) } ?? "")" }

    static func context(of fact: Fact) -> String? {
        fact.sealedContext.flatMap { open($0) }
    }

    // MARK: Numbers

    static func reveal(_ fact: Fact, context: LAContext) throws -> String {
        try openNumber(fact.sealedValue, context: context)
    }

    private static func openNumber(_ sealed: Data, context: LAContext) throws -> String {
        // Only the check in use reads from memory: another one must show that it can open numbers.
        let isInUse = context === VaultSession.shared.context
        if isInUse, let number = opened.numbers[sealed] { return number }
        let number = try Sealer.shared.openSensitive(sealed, context: context)
        if isInUse { opened.keep(number: number, for: sealed) }
        return number
    }

    /// A number as a view draws it: in full when it's open already, else masked. It never waits for the Secure
    /// Enclave (see `NumberReader`).
    static func shown(_ number: SealedNumber) -> String {
        if VaultSession.shared.context == nil {
            opened.want(number.sealed)
        } else if let value = opened.numbers[number.sealed] {
            return value
        }
        return number.hint == nil ? "•••• •• ••••" : masked(hint: number.hint)
    }

    /// Whether a number is open in memory.
    static func isOpen(_ number: SealedNumber) -> Bool { opened.numbers[number.sealed] != nil }

    static func alternate(of fact: Fact, context: LAContext?) -> String? {
        guard let sealed = fact.sealedAlternate else { return nil }
        if fact.isSensitive {
            guard let context else { return nil }
            return try? openNumber(sealed, context: context)
        }
        return open(sealed)
    }

    /// Opens numbers away from the main actor, so that nothing on screen waits for the Secure Enclave, which
    /// takes 10 to 30 ms for each. Found by their sealed data. Throws when the check can't open one of them.
    static func openNumbers(_ sealed: [Data], context: LAContext) async throws -> [Data: String] {
        let isInUse = context === VaultSession.shared.context
        var numbers: [Data: String] = [:]
        if isInUse { for data in sealed { numbers[data] = opened.numbers[data] } }
        let closed = sealed.filter { numbers[$0] == nil }
        guard !closed.isEmpty else { return numbers }
        let found = try await NumberOpener(context: context).open(closed)
        // Dossier can lock while the numbers open. Then the check is gone, and they aren't kept.
        if isInUse, context === VaultSession.shared.context {
            for (sealed, number) in found { opened.keep(number: number, for: sealed) }
        }
        return numbers.merging(found) { $1 }
    }

    /// The numbers, when every one of them is open already and Dossier is unlocked. Nil otherwise.
    static func numbersInMemory(_ sealed: [Data]) -> [Data: String]? {
        guard VaultSession.shared.context != nil else { return nil }
        var numbers: [Data: String] = [:]
        for data in sealed {
            guard let number = opened.numbers[data] else { return nil }
            numbers[data] = number
        }
        return numbers
    }

    // MARK: Memory

    /// Dossier is on screen and unlocked: values stay in memory once they are open. Pictures of pages too.
    static func startKeepingValues() {
        opened.startKeepingOrdinary()
        PagePictures.shared.open()
    }

    /// Dossier locked or left the screen: the ordinary values go. Numbers go when their check ends.
    static func stopKeepingValues() {
        opened.stopKeepingOrdinary()
        dropCollections()
        PagePictures.shared.close()
    }

    /// The iPhone needs memory: the ordinary values go, and open again when a screen needs them.
    static func memoryWarning() {
        opened.dropOrdinary()
        dropCollections()
        VaultFacts.forget()
        PagePictures.shared.dropMemory()
    }

    /// "Delete all extracted data": nothing that was open stays.
    static func forgetAll() {
        opened.dropAll()
        dropCollections()
        VaultFacts.forget()
        PagePictures.shared.forgetAll()
    }

    /// The text to search and the facts for Siri are made of ordinary values, so they stay and go with them.
    private static func dropCollections() {
        searchText = nil
        knowledge = nil
    }

    static func keep(_ text: SearchText) {
        if opened.keepsOrdinary { searchText = text }
    }

    static func keep(_ knowledge: KnowledgeSnapshot.Kept) {
        if opened.keepsOrdinary { self.knowledge = knowledge }
    }

    /// The search ended, or a document changed.
    static func dropSearchText() { searchText = nil }

    /// You typed this number, so it's open already.
    static func keep(number: String, for sealed: Data) { opened.keep(number: number, for: sealed) }

    fileprivate static func checkStarted(_ numbers: [Data: String]) { opened.startKeepingNumbers(numbers) }

    fileprivate static func checkEnded() { opened.stopKeepingNumbers() }

    // MARK: Showing and copying

    /// A display string for a value: dates as "14 Mar 2029".
    static func display(_ value: String, for key: FactKey) -> String {
        if key.isDate || key == .detail, let date = SimpleDate(iso: value) { return date.display }
        return value
    }

    /// How long a copied number stays on the clipboard.
    static let sensitiveCopyLifetime: TimeInterval = 60

    /// Copies a value. Numbers stay on this device's clipboard only and are cleared after a minute; other
    /// values are an ordinary copy.
    static func copy(_ value: String, sensitive: Bool = true) {
        if sensitive {
            UIPasteboard.general.setItems(
                [[UTType.plainText.identifier: value]],
                options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(sensitiveCopyLifetime)]
            )
        } else {
            UIPasteboard.general.string = value
        }
    }
}

/// Opens numbers with a check that passed, away from the main actor. `LAContext` isn't marked for use on other
/// threads, but the Keychain takes it on any of them.
nonisolated struct NumberOpener: @unchecked Sendable {
    let context: LAContext

    @concurrent
    func open(_ sealed: [Data]) async throws -> [Data: String] {
        var numbers: [Data: String] = [:]
        for data in sealed where numbers[data] == nil {
            numbers[data] = try Sealer.shared.openSensitive(data, context: context)
        }
        return numbers
    }

    /// How long a start may take. One number takes 10 to 30 ms; the ones that don't fit open when a screen
    /// shows them.
    static let startTime: Duration = .milliseconds(400)

    /// Whether the check can open numbers, and the ones in `wanted` that it opened. Nil when it can't: an
    /// unlock with the passcode.
    @concurrent
    func start(_ wanted: [Data]) async -> [Data: String]? {
        let begin = ContinuousClock.now
        guard canOpenNumbers() else { return nil }
        var numbers: [Data: String] = [:]
        // The ones asked for last are the ones on screen.
        for data in wanted.reversed() where ContinuousClock.now - begin < Self.startTime {
            if let number = try? Sealer.shared.openSensitive(data, context: context) { numbers[data] = number }
        }
        return numbers
    }

    /// Seals a short test value to the number key and opens it with the check.
    func canOpenNumbers() -> Bool {
        guard let probe = try? VaultKeys.shared.sealSensitive(Data("probe".utf8)) else { return false }
        return (try? VaultKeys.shared.openSensitive(probe, context: context)) != nil
    }
}

/// The Face ID check that unlocked Dossier, kept until the app locks again. Every number opens with it, so
/// you look once per unlock and not once per value.
@Observable
final class VaultSession {
    static let shared = VaultSession()

    /// A check that can open numbers. Nil while Dossier is locked, or before the first look when the app
    /// lock is off.
    private(set) var context: LAContext? {
        didSet { Authenticator.unlocked = context }
    }

    /// Counts the times Dossier locked, so that a check that was still starting isn't kept after a lock.
    @ObservationIgnored private var ends = 0
    /// The pages that show numbers in full, or are about to.
    @ObservationIgnored private var pages: [() -> RevealState?] = []

    /// Keeps a check that just passed, if it can open numbers. An unlock with the passcode can't (the
    /// number key needs Face ID), so the first number then asks for Face ID once, and that check is kept.
    ///
    /// The numbers that screens showed the end of open first, away from the main actor, so they show in full
    /// as soon as the check is in use, and nothing on screen stops for them.
    @discardableResult
    func start(_ context: LAContext) async -> Bool {
        // Never show a prompt from here: a check that isn't enough is dropped, not repeated.
        context.interactionNotAllowed = true
        let ends = ends
        guard let numbers = await NumberOpener(context: context).start(VaultReader.opened.wantedNumbers) else { return false }
        guard ends == self.ends else { return false }
        VaultReader.checkStarted(numbers)
        self.context = context
        return true
    }

    /// This page hides its numbers when the check ends. With the app lock off nothing else hides them, because
    /// Dossier then never locks.
    func hidesAtEnd(_ page: RevealState) {
        pages.removeAll { $0() == nil || $0() === page }
        pages.append { [weak page] in page }
    }

    /// Dossier locked: numbers need a new check, and the ones that were open are dropped.
    func end() {
        ends += 1
        VaultReader.checkEnded()
        for page in pages { page()?.hide() }
        pages = []
        context?.invalidate()
        context = nil
    }
}
