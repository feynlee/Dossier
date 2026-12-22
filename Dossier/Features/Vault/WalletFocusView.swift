import SwiftData
import SwiftUI

/// A Key document brought forward, like a pass in Apple Wallet. The tapped card flies from its place in the deck to
/// the top of the screen, and its fields fade in under it. Only that card shows: the other cards fade and sink.
///
/// Tap the card, pull it down, or tap Done to put it back.
struct WalletFocusView: View {
    /// The card that is out of the deck; nil while the deck has them all. The view stays in place either way, so its
    /// parts fade and slide as they come and go.
    let card: VaultCard?
    /// Whether the card is in front, or on its way there. When this turns false, it flies back.
    let isForward: Bool
    /// The card's document, for its fields.
    let document: SourceDocument?
    /// The card's place in the deck. Nil when the deck doesn't have the card any more.
    let deck: (VaultCard) -> WalletPlace?
    /// Brings the card forward again, for a tap while it's on its way back.
    let onSelect: (VaultCard) -> Void
    /// Puts the cards back in the deck; then runs the action, if any.
    let onClose: (_ then: (() -> Void)?) -> Void
    /// Opens the document's page, after the cards are back.
    let onOpen: (VaultCard) -> Void

    @State private var pull = CardPull()

    private static let barHeight: CGFloat = 52
    private static let cardTop = barHeight + 8
    private static let margin: CGFloat = 16

    /// The bar and the fields follow the card in, once it's nearly there; they go first when it goes back.
    private static let arrival = Animation.easeOut(duration: 0.3).delay(0.15)
    private static let departure = Animation.easeIn(duration: 0.15)

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                // This ZStack stays; its parts come and go, so each one's transition runs. While they fade out, a
                // tap goes to the Vault behind them.
                ZStack(alignment: .topLeading) {
                    if let card, isForward { page(card, size: geometry.size) }
                }
                .allowsHitTesting(isForward)
                if let card { flyingCard(card, in: geometry) }
            }
        }
    }

    /// All but the card. The order on top of each other is given: a part that goes would else slip behind another.
    @ViewBuilder private func page(_ card: VaultCard, size: CGSize) -> some View {
        Color(.systemGroupedBackground)
            .ignoresSafeArea()
            .transition(.opacity)
            .zIndex(0)

        topBar(card)
            .frame(width: size.width, height: Self.barHeight)
            .transition(.asymmetric(insertion: .opacity.animation(Self.arrival), removal: .opacity.animation(Self.departure)))
            .zIndex(1)

        details(card)
            .frame(width: size.width, height: max(size.height - Self.cardTop - WalletStack.cardHeight - 16, 120))
            .offset(y: Self.cardTop + WalletStack.cardHeight + 16)
            .modifier(FadesWithPull(pull: pull))
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .offset(y: 30)).animation(Self.arrival),
                removal: .opacity.animation(Self.departure)
            ))
            .zIndex(1)
    }

    private func flyingCard(_ card: VaultCard, in geometry: GeometryProxy) -> some View {
        let size = geometry.size, frame = geometry.frame(in: .global)
        let front = CGPoint(x: frame.minX + Self.margin, y: frame.minY + Self.cardTop)
        return FlyingCard(
            card: card, isForward: isForward, front: front, deck: deck(card), pull: pull,
            onSelect: onSelect, onClose: { onClose(nil) }
        )
        .frame(width: size.width - 2 * Self.margin, height: WalletStack.cardHeight)
        .position(x: size.width / 2, y: Self.cardTop + WalletStack.cardHeight / 2)
        .id(card.id)
        .transition(.identity)
        .gesture(pullDown, isEnabled: isForward)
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
                    // From where the finger left it, straight to the deck.
                    withAnimation(VaultActions.cardSpring) { pull.distance = 0 }
                } else {
                    withAnimation(.spring(duration: 0.3, bounce: 0.3)) { pull.distance = 0 }
                }
            }
    }

    // MARK: Parts

    private func topBar(_ card: VaultCard) -> some View {
        HStack {
            Text(card.type)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Done") { onClose(nil) }
                .fontWeight(.semibold)
                .buttonStyle(.glass)
        }
        .padding(.horizontal, 16)
    }

    private func details(_ card: VaultCard) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CardFieldsReader(document: document)
                Text("Tap a field to copy it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                Button {
                    onClose { onOpen(card) }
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
                    onClose { KeyDocuments.update { $0.remove(card.hash, kind: card.kind) } }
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

// MARK: Flight

/// The card that is out of the deck, and the cards that lie on top of it there. The first frame draws them just as
/// the deck does. Then the card flies to the front, and the others fade and sink like the rest of the deck. When
/// `isForward` turns false, all of it goes back the same way.
private struct FlyingCard: View {
    let card: VaultCard
    let isForward: Bool
    /// The top left corner of its place in front, in the window.
    let front: CGPoint
    /// Its place in the deck. With none, and with Reduce Motion, the card fades in front instead of flying.
    let deck: WalletPlace?
    let pull: CardPull
    /// Brings a card forward, for a tap on it on the way back.
    let onSelect: (VaultCard) -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False in the first frame only, which draws the card in the deck.
    @State private var hasLeft = false

    var body: some View {
        let isUp = isForward && hasLeft
        let start = reduceMotion ? nil : deck
        let down = start.map { CGSize(width: $0.origin.x - front.x, height: $0.origin.y - front.y) } ?? .zero
        let covering = start?.covering ?? []
        WalletCard(card: card, isFront: isUp || covering.isEmpty)
            .onTapGesture { if isForward { onClose() } else { onSelect(card) } }
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("focused card")
            .accessibilityHint("Puts the cards back.")
            .accessibilityAction(.escape) { onClose() }
            .offset(isUp ? .zero : down)
            .modifier(MovesWithPull(pull: pull))
            .opacity(isUp || start != nil ? 1 : 0)
            .overlay {
                ForEach(Array(covering.enumerated()), id: \.element.id) { index, other in
                    WalletCard(card: other, isFront: index == covering.count - 1)
                        .offset(x: down.width, y: down.height + CGFloat(index + 1) * WalletStack.peek + (isUp ? WalletStack.sink : 0))
                        .opacity(isUp ? 0 : 1)
                        .onTapGesture { onSelect(other) }
                }
                .allowsHitTesting(!isForward)
                .accessibilityHidden(true)
            }
            .onAppear { withAnimation(VaultActions.cardSpring) { hasLeft = true } }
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
        .background(Color.dsSurface)
        // The color of a copied row stops at the round corners too.
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
