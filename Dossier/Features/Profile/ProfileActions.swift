import LocalAuthentication
import SwiftUI

/// What you can do with a value in Personal information. All rows hold this one object, so that a row is drawn
/// again only when its own value changes.
@Observable
final class ProfileActions {
    /// The row just copied: its source line reads "Copied" for a moment, under the value.
    private(set) var copiedRow: ProfileItem.ID?
    /// What was copied, shown at the bottom of the screen for a moment.
    private(set) var copyNote: CopyNote?
    private(set) var copyCount = 0
    /// The value in the editor.
    var editing: ProfileKey?
    var editingDetail: EditedDetail?
    var deleting: ProfileItem?

    let unlocked = UnlockState()
    /// Opens a document that shows this value, on its field when there is one.
    @ObservationIgnored var open: (ProfileSource, ProfileItem) -> Void = { _, _ in }

    struct CopyNote: Equatable {
        var title: String
        /// Numbers are cleared from the clipboard after a minute.
        var clears: Bool
    }

    struct EditedDetail {
        var item: ProfileItem
        var value: String
    }

    // MARK: Copying

    /// Copies the value. A number needs no Face ID while Dossier is unlocked. A value the documents disagree
    /// on, or one Dossier doesn't have yet, opens the editor instead: there's nothing to copy.
    func tap(_ item: ProfileItem) {
        switch item.value {
        case _ where item.needsChoice, nil: if item.key != nil { edit(item) }
        case .text(let value): copied(value, of: item)
        case .number(let number): unlocked.open(number) { self.copied($0, of: item, clears: true) }
        }
    }

    /// Copies a date as US forms ask for it.
    func copyUSDate(of item: ProfileItem) {
        if let date = item.usDate { copied(date, of: item) }
    }

    private func copied(_ value: String, of item: ProfileItem, clears: Bool = false) {
        VaultReader.copy(value, sensitive: clears)
        withAnimation(.snappy) {
            copiedRow = item.id
            copyNote = CopyNote(title: "\(item.label) copied", clears: clears)
        }
        copyCount += 1
    }

    /// Takes "Copied" away again after a moment. Runs in a task for each copy, so a new copy starts it again.
    func fadeCopyNote() async {
        let count = copyCount
        guard count > 0 else { return }
        try? await Task.sleep(for: .seconds(1.2))
        // Something else copied meanwhile has a moment of its own.
        guard count == copyCount else { return }
        withAnimation(.snappy) { copiedRow = nil }
        try? await Task.sleep(for: .seconds(1.8))
        guard count == copyCount else { return }
        withAnimation(.snappy) { copyNote = nil }
    }

    // MARK: Editing

    func edit(_ item: ProfileItem) {
        if let key = item.key {
            editing = key
        } else if case .number(let number) = item.value {
            unlocked.open(number) { self.editingDetail = EditedDetail(item: item, value: $0) }
        } else {
            editingDetail = EditedDetail(item: item, value: item.stored ?? "")
        }
    }
}

/// Opens numbers with the check that unlocked Dossier, so they show in full with no second Face ID.
@Observable
final class UnlockState {
    /// The unlock's check, while Dossier is unlocked and it can open numbers.
    var context: LAContext? { VaultSession.shared.context }
    var error: String?

    /// Runs the action with the unlock's check. Face ID is asked for only when there's none (the app lock
    /// is off, or you unlocked with the passcode), and that check is then kept until the app locks.
    func unlock(then action: @escaping (LAContext) -> Void = { _ in }) {
        if let context {
            action(context)
            return
        }
        Task {
            do {
                let context = try await Authenticator.authenticate(reason: "Show your document numbers")
                await VaultSession.shared.start(context)
                action(context)
            } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
                // You chose not to look: numbers stay masked.
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Opens a number with that check, away from the main actor, and gives it to the action.
    func open(_ number: SealedNumber, then action: @escaping (String) -> Void) {
        unlock { context in
            Task {
                guard let value = try? await VaultReader.openNumbers([number.sealed], context: context)[number.sealed] else { return }
                action(value)
            }
        }
    }
}
