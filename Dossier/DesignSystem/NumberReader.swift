import SwiftUI

/// Draws a field's value with `content`. A number comes in full while Dossier is unlocked, and as
/// `•••• •• 4821` while it's locked.
struct FieldValueReader<Content: View>: View {
    let value: FieldValue
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        switch value {
        case .text(let text): content(text)
        case .number(let number): NumberReader(number: number, content: content)
        }
    }
}

/// Draws a number with `content`. One that isn't open yet opens away from the main actor, because each takes 10
/// to 30 ms, and it shows masked for that moment. The numbers a screen showed while Dossier was locked open with
/// the unlock (`VaultSession`), so they come in full at once.
struct NumberReader<Content: View>: View {
    let number: SealedNumber
    @ViewBuilder let content: (String) -> Content

    /// How many times this view opened a number.
    @State private var opens = 0

    var body: some View {
        let session = VaultSession.shared.context
        // Read here, so that the view is drawn again after it opened the number.
        let _ = opens
        content(VaultReader.shown(number))
            .task(id: Request(number: number, session: session.map(ObjectIdentifier.init))) {
                guard let session, !VaultReader.isOpen(number) else { return }
                _ = try? await VaultReader.openNumbers([number.sealed], context: session)
                opens += 1
            }
    }

    private struct Request: Equatable {
        var number: SealedNumber
        var session: ObjectIdentifier?
    }
}
