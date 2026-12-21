import LocalAuthentication
import SwiftData
import SwiftUI

/// A sensitive value: shown in full while Dossier is unlocked. Masked as `•••• •• 4821` in a chip only when
/// the unlock can't open numbers (the app lock is off, or you unlocked with the passcode); one Face ID then
/// opens every number until the app locks.
struct MaskedValueView: View {
    let masked: String
    let revealed: String?
    let onReveal: () -> Void

    var body: some View {
        if let revealed {
            Text(revealed)
                .font(.dsFieldValue)
                .textSelection(.enabled)
        } else {
            Button(action: onReveal) {
                HStack(spacing: 8) {
                    Text(masked)
                        .font(.dsFieldValue)
                        .foregroundStyle(.primary)
                    Image(systemName: "faceid")
                        .font(.footnote)
                        .foregroundStyle(Color.dsTint)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(uiColor: .systemGray), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Masked. Reveal with Face ID")
        }
    }
}

/// Session state for revealed sensitive values on one screen.
@Observable
final class RevealState {
    private(set) var values: [PersistentIdentifier: String] = [:]
    /// Second readings of sensitive facts in the review queue, opened with the same Face ID check.
    private(set) var alternates: [PersistentIdentifier: String] = [:]
    /// Whether Face ID was passed on this screen. Numbers and the file stay shown until you leave the screen
    /// or the app.
    private(set) var isUnlocked = false
    /// Face ID is being asked for.
    private(set) var isAuthenticating = false
    var error: String?
    /// Counts the times the screen hid its numbers, so that numbers still opening then don't show after it.
    @ObservationIgnored private var hides = 0

    /// A number on the screen, still sealed.
    private struct Sealed {
        var id: PersistentIdentifier
        var value: Data
        var alternate: Data?
    }

    /// Opens every number on the screen. The check that unlocked Dossier is tried first without showing
    /// anything (and `reusing`, if given); Face ID is asked for only if none works, and that check is then
    /// kept for every other number until the app locks.
    ///
    /// Numbers that are open already show at once. Others open away from the main actor, because each one
    /// takes 10 to 30 ms and the screen is often still moving into place.
    func reveal(_ facts: [Fact], reason: String, reusing recent: LAContext? = nil, then: @escaping () -> Void = {}) {
        let sealed = facts.filter(\.isSensitive).map { Sealed(id: $0.persistentModelID, value: $0.sealedValue, alternate: $0.sealedAlternate) }
        if let numbers = VaultReader.numbersInMemory(sealed.flatMap { [$0.value] + ($0.alternate.map { [$0] } ?? []) }) {
            show(sealed, numbers)
            then()
            return
        }
        Task {
            var checks: [LAContext] = []
            for case let check? in [VaultSession.shared.context, recent] where !checks.contains(where: { $0 === check }) { checks.append(check) }
            for check in checks {
                check.interactionNotAllowed = true
                if let isShown = try? await open(sealed, with: check) {
                    if isShown { then() }
                    return
                }
            }
            isAuthenticating = true
            defer { isAuthenticating = false }
            do {
                let check = try await Authenticator.authenticate(reason: reason)
                await VaultSession.shared.start(check)
                if try await open(sealed, with: check) { then() }
            } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
                // You chose not to unlock: the screen stays locked, with its Unlock button.
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Opens the numbers with a check that already passed. Throws if the check can't open them. False if the
    /// screen hid its numbers meanwhile: then none show.
    private func open(_ sealed: [Sealed], with check: LAContext) async throws -> Bool {
        let hides = hides
        var numbers = try await VaultReader.openNumbers(sealed.map(\.value), context: check)
        for alternate in sealed.compactMap(\.alternate) where numbers[alternate] == nil {
            // A second reading that doesn't open is left out, and the number still shows.
            guard let opened = try? await VaultReader.openNumbers([alternate], context: check) else { continue }
            numbers.merge(opened) { $1 }
        }
        guard hides == self.hides else { return false }
        show(sealed, numbers)
        return true
    }

    private func show(_ sealed: [Sealed], _ numbers: [Data: String]) {
        for number in sealed {
            values[number.id] = numbers[number.value]
            alternates[number.id] = number.alternate.flatMap { numbers[$0] }
        }
        isUnlocked = true
    }

    func value(for fact: Fact) -> String? { value(for: fact.persistentModelID) }

    func value(for id: PersistentIdentifier) -> String? { values[id] }

    func alternate(for id: PersistentIdentifier) -> String? { alternates[id] }

    func hide() {
        hides += 1
        values = [:]
        alternates = [:]
        isUnlocked = false
    }
}

