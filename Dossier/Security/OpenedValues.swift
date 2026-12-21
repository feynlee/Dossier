import Foundation

/// Values that are open already, so that a screen doesn't open the same ones again. Found by their sealed
/// data, which is different each time a value is sealed. In memory only: nothing here is ever written, sent
/// or logged.
///
/// - Ordinary values stay while Dossier is on screen and unlocked.
/// - Numbers stay while the Face ID check that opened them does (see `VaultSession`).
nonisolated struct OpenedValues {
    private(set) var ordinary: [Data: String] = [:]
    private(set) var numbers: [Data: String] = [:]
    /// Numbers a screen showed only the end of, newest last: the first ones to open after the next check.
    private(set) var wantedNumbers: [Data] = []

    /// Dossier is on screen and unlocked.
    private(set) var keepsOrdinary = false
    /// A Face ID check that opens numbers is in use.
    private(set) var keepsNumbers = false

    /// More values than any vault shows. Past this, a cache starts again from nothing.
    static let limit = 20_000
    /// Enough for the wallet's cards and Personal information.
    static let wantedLimit = 24

    // MARK: Ordinary values

    mutating func keep(_ value: String, for sealed: Data) {
        guard keepsOrdinary else { return }
        if ordinary.count >= Self.limit { ordinary.removeAll() }
        ordinary[sealed] = value
    }

    mutating func startKeepingOrdinary() { keepsOrdinary = true }

    /// Drops the ordinary values and keeps no new ones until `startKeepingOrdinary()`.
    mutating func stopKeepingOrdinary() {
        keepsOrdinary = false
        dropOrdinary()
    }

    mutating func dropOrdinary() { ordinary = [:] }

    /// The vault was emptied and its keys are gone.
    mutating func dropAll() {
        ordinary = [:]
        numbers = [:]
        wantedNumbers = []
    }

    // MARK: Numbers

    mutating func keep(number: String, for sealed: Data) {
        guard keepsNumbers else { return }
        if numbers.count >= Self.limit { numbers.removeAll() }
        numbers[sealed] = number
    }

    /// A check that opens numbers starts. `opened` holds the numbers it opened already. When it takes over
    /// from another check that is still good, the numbers that one opened stay too.
    mutating func startKeepingNumbers(_ opened: [Data: String] = [:]) {
        keepsNumbers = true
        numbers.merge(opened) { $1 }
        wantedNumbers = []
    }

    /// The check ended: every number goes.
    mutating func stopKeepingNumbers() {
        keepsNumbers = false
        numbers = [:]
        wantedNumbers = []
    }

    /// A screen showed only the end of this number, because no check could open it.
    mutating func want(_ sealed: Data) {
        guard !keepsNumbers else { return }
        if let index = wantedNumbers.firstIndex(of: sealed) {
            // Already last: what a screen that draws again asks for most often.
            if index == wantedNumbers.count - 1 { return }
            wantedNumbers.remove(at: index)
        }
        wantedNumbers.append(sealed)
        if wantedNumbers.count > Self.wantedLimit { wantedNumbers.removeFirst() }
    }
}
