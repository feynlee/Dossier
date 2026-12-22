import SwiftData
import SwiftUI

/// A Key document brought forward, like a pass in Apple Wallet. The tapped card flies from the deck to the
/// top of the screen (the deck and this view share a `matchedGeometryEffect` namespace) and its fields fade in
/// under it. Only that card shows: the other cards fade in the deck behind.
///
/// Tap the card, pull it down, or tap Done to put it back.
struct WalletFocusView: View {
    /// The card forward; nil while the cards are in the deck. The view stays in place either way, so its parts
    /// fade and slide as they come and go.
    let focused: VaultCard?
    /// The focused card's document, for its fields.
    let document: SourceDocument?
    let namespace: Namespace.ID
    /// Puts the cards back in the deck; then runs the action, if any.
    let onClose: (_ then: (() -> Void)?) -> Void
    /// Opens the document's page, after the cards are back.
    let onOpen: (VaultCard) -> Void

    @State private var pull = CardPull()

    private static let barHeight: CGFloat = 52

    var body: some View {
        GeometryReader { geometry in
            // The ZStack stays; its parts come and go, so each one's transition runs.
            ZStack(alignment: .topLeading) {
                if let focused {
                    content(focused, size: geometry.size)
                }
            }
        }
        .allowsHitTesting(focused != nil)
    }

    @ViewBuilder private func content(_ focused: VaultCard, size: CGSize) -> some View {
        let width = size.width - 32
        let cardTop = Self.barHeight + 8
        Color(.systemGroupedBackground)
            .ignoresSafeArea()
            .transition(.opacity)

        topBar(focused)
            .frame(width: size.width, height: Self.barHeight)
            .transition(.opacity)

        details(focused)
            .frame(width: size.width, height: max(size.height - cardTop - WalletStack.cardHeight - 16, 120))
            .offset(y: cardTop + WalletStack.cardHeight + 16)
            .modifier(FadesWithPull(pull: pull))
            .transition(.asymmetric(
                // The fields follow the card in, once it's nearly there; they go at once when it goes back.
                insertion: .opacity.combined(with: .offset(y: 30)).animation(.easeOut(duration: 0.3).delay(0.15)),
                removal: .opacity.animation(.easeIn(duration: 0.15))
            ))

        // The card, placed with `position` (a layout change), so matchedGeometryEffect sees where it is.
        // Only this card shows: the others stay in the deck, faded, until you put it back.
        WalletCard(card: focused, isFront: true)
            .frame(width: width, height: WalletStack.cardHeight)
            .matchedGeometryEffect(id: focused.hash, in: namespace)
            .modifier(MovesWithPull(pull: pull))
            .transition(.identity)
            .position(x: size.width / 2, y: cardTop + WalletStack.cardHeight / 2)
            .zIndex(50)
            .onTapGesture { onClose(nil) }
            .gesture(pullDown)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("focused card")
            .accessibilityHint("Puts the cards back.")
    }

    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                // Down follows the finger; up gives a little.
                let y = value.translation.height
                pull.distance = y > 0 ? y : y / 6
            }
            .onEnded { value in
                if value.translation.height > CardPull.toClose || value.predictedEndTranslation.height > CardPull.toClose * 2 {
                    onClose(nil)
                    pull.distance = 0
                } else {
                    withAnimation(.spring(duration: 0.3, bounce: 0.3)) { pull.distance = 0 }
                }
            }
    }

    // MARK: Parts

    private func topBar(_ focused: VaultCard) -> some View {
        HStack {
            Text(focused.type)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Done") { onClose(nil) }
                .fontWeight(.semibold)
                .buttonStyle(.glass)
        }
        .padding(.horizontal, 16)
    }

    private func details(_ focused: VaultCard) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CardFieldsReader(document: document)
                Text("Tap a field to copy it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                Button {
                    onClose { onOpen(focused) }
                } label: {
                    Label("Open Document", systemImage: "doc.text")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(Color.dsTint)
                .accessibilityIdentifier("open document")
                Button(role: .destructive) {
                    onClose { KeyDocuments.update { $0.remove(focused.hash, kind: focused.kind) } }
                } label: {
                    Label("Remove from Key Documents", systemImage: "rectangle.stack.badge.minus")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("remove key document")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: Pulling the card

/// How far you've pulled the card down. It changes with every move of the finger, so only the two modifiers
/// below read it: the card moves and the fields fade, and none of them is made again.
@Observable
private final class CardPull {
    /// Pull the card down this far to put it back.
    static let toClose: CGFloat = 110

    var distance: CGFloat = 0
}

private struct MovesWithPull: ViewModifier {
    let pull: CardPull

    func body(content: Content) -> some View {
        content.offset(y: pull.distance)
    }
}

private struct FadesWithPull: ViewModifier {
    let pull: CardPull

    func body(content: Content) -> some View {
        content.opacity(1 - min(pull.distance / CardPull.toClose, 1) * 0.6)
    }
}

// MARK: Fields

/// A field of the card in front, ready to show.
nonisolated struct CardField: Identifiable, Equatable, Sendable {
    let id: PersistentIdentifier
    let key: FactKey
    let label: String
    let value: FieldValue
    let isSensitive: Bool

    /// The fields that have a value, in the document's order. Each fact is read once.
    @MainActor
    static func all(of document: SourceDocument) -> [CardField] {
        document.facts
            .filter { $0.status != .superseded }
            .map { (fact: $0, order: ($0.key.sortOrder, $0.position)) }
            .sorted { $0.order < $1.order }
            .compactMap { fact, _ in
                guard let value = FieldValue(fact) else { return nil }
                let key = fact.key
                return CardField(id: fact.persistentModelID, key: key, label: fact.displayLabel, value: value.displayed(for: key), isSensitive: fact.isSensitive)
            }
    }
}

/// Reads the document's fields when its card comes forward, and again only when the document changes.
private struct CardFieldsReader: View {
    let document: SourceDocument?

    var body: some View {
        CardFieldList(fields: document.map { CardField.all(of: $0) } ?? [])
    }
}

private struct CardFieldList: View {
    let fields: [CardField]

    /// The field just copied: it reads "Copied" for a moment.
    @State private var copied: PersistentIdentifier?

    /// More rows than fit the screen are made as you scroll to them, so a long health record comes forward as
    /// fast as a passport.
    private static let mostRowsAtOnce = 30

    var body: some View {
        Group {
            if fields.count > Self.mostRowsAtOnce {
                LazyVStack(spacing: 0) { rows }
            } else {
                VStack(spacing: 0) { rows }
            }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.dsSurface))
    }

    @ViewBuilder private var rows: some View {
        if fields.isEmpty {
            Text("No fields read from this document yet.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
            if index > 0 { Divider().padding(.leading, 14) }
            FieldValueReader(value: field.value) { value in
                row(field, value: value)
            }
        }
    }

    private func row(_ field: CardField, value: String) -> some View {
        let isCopied = copied == field.id
        return Button {
            VaultReader.copy(value, sensitive: field.isSensitive)
            withAnimation(.snappy) { copied = field.id }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if copied == field.id { withAnimation(.snappy) { copied = nil } }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                if isCopied {
                    Label("Copied", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.dsTint)
                } else {
                    Text(field.label).font(.footnote).foregroundStyle(.secondary)
                }
                Text(value)
                    .font(field.isSensitive ? .dsFieldValue : .body)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isCopied ? Color.dsTintSoft : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCopied ? "\(field.label) copied" : "\(field.label), \(value)")
        .accessibilityHint("Copies the value.")
    }
}
