import SwiftData
import SwiftUI

/// A Key document brought forward, like a pass in Apple Wallet. The tapped card flies from the deck to the
/// top of the screen (the deck and this view share a `matchedGeometryEffect` namespace), the other cards drop
/// to a small stack at the bottom, and the card's fields show under it.
///
/// Tap the card, pull it down, or tap Done to put the cards back. Tap a card in the bottom stack to bring
/// that one forward instead.
struct WalletFocusView: View {
    /// Every Key document, top of the screen first, as the deck shows them.
    let cards: [SourceDocument]
    /// The card forward; nil while the cards are in the deck. The view stays in place either way, so its parts
    /// fade and slide as they come and go.
    let focused: SourceDocument?
    let namespace: Namespace.ID
    /// Brings another card forward.
    let onSelect: (SourceDocument) -> Void
    /// Puts the cards back in the deck; then runs the action, if any.
    let onClose: (_ then: (() -> Void)?) -> Void
    /// Opens the document's page, after the cards are back.
    let onOpen: (SourceDocument) -> Void

    /// The field just copied: it reads "Copied" for a moment.
    @State private var copied: PersistentIdentifier?
    /// How far you've pulled the card down.
    @State private var pull: CGFloat = 0

    private static let barHeight: CGFloat = 52
    /// How much of each card in the bottom stack shows.
    private static let restPeek: CGFloat = 12
    /// How much of the first card in the bottom stack shows.
    private static let restVisible: CGFloat = 60
    /// Pull the card down this far to put it back.
    private static let pullToClose: CGFloat = 110

    private var others: [SourceDocument] { cards.filter { $0 != focused } }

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
        .onChange(of: focused) { copied = nil }
    }

    @ViewBuilder private func content(_ focused: SourceDocument, size: CGSize) -> some View {
        let width = size.width - 32
        let cardTop = Self.barHeight + 8
        let restTop = self.restTop(height: size.height)
        Color(.systemGroupedBackground)
            .ignoresSafeArea()
            .transition(.opacity)

        topBar(focused)
            .frame(width: size.width, height: Self.barHeight)
            .transition(.opacity)

        details(focused)
            .frame(width: size.width, height: max(restTop - cardTop - WalletStack.cardHeight - 20, 120))
            .offset(y: cardTop + WalletStack.cardHeight + 16)
            .opacity(1 - min(pull / Self.pullToClose, 1) * 0.6)
            .transition(.opacity.combined(with: .offset(y: 40)))

        // The cards, each placed with `position` (a layout change), so matchedGeometryEffect sees where
        // it is. Bottom stack first, so the focused card is drawn over it.
        ForEach(Array(others.enumerated()), id: \.element.persistentModelID) { position, card in
            WalletCard(document: card, isFront: false)
                .frame(width: width, height: WalletStack.cardHeight)
                .matchedGeometryEffect(id: card.contentHash, in: namespace)
                .transition(.identity)
                .position(x: size.width / 2, y: restTop + CGFloat(position) * Self.restPeek + WalletStack.cardHeight / 2)
                .zIndex(Double(position))
                .onTapGesture { onSelect(card) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("key document \(card.libraryName ?? card.title)")
                .accessibilityHint("Brings this card forward.")
        }

        WalletCard(document: focused, isFront: true)
            .frame(width: width, height: WalletStack.cardHeight)
            .matchedGeometryEffect(id: focused.contentHash, in: namespace)
            .transition(.identity)
            .position(x: size.width / 2, y: cardTop + WalletStack.cardHeight / 2)
            .offset(y: pull)
            .zIndex(50)
            .onTapGesture { onClose(nil) }
            .gesture(pullDown)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("focused card")
            .accessibilityHint("Puts the cards back.")
    }

    /// The top of the small stack at the bottom: the first card shows its top edge, each one after it a
    /// little less.
    private func restTop(height: CGFloat) -> CGFloat {
        guard !others.isEmpty else { return height }
        return height - Self.restVisible - CGFloat(others.count - 1) * Self.restPeek
    }

    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                // Down follows the finger; up gives a little.
                let y = value.translation.height
                pull = y > 0 ? y : y / 6
            }
            .onEnded { value in
                if value.translation.height > Self.pullToClose || value.predictedEndTranslation.height > Self.pullToClose * 2 {
                    onClose(nil)
                    pull = 0
                } else {
                    withAnimation(.spring(duration: 0.3, bounce: 0.3)) { pull = 0 }
                }
            }
    }

    // MARK: Parts

    private func topBar(_ focused: SourceDocument) -> some View {
        HStack {
            Text(focused.kind == .other ? focused.title : focused.kind.displayName)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Done") { onClose(nil) }
                .fontWeight(.semibold)
                .buttonStyle(.glass)
        }
        .padding(.horizontal, 16)
    }

    private func details(_ focused: SourceDocument) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    let fields = Self.fields(of: focused)
                    if fields.isEmpty {
                        Text("No fields read from this document yet.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                    ForEach(Array(fields.enumerated()), id: \.element.fact.persistentModelID) { index, field in
                        if index > 0 { Divider().padding(.leading, 14) }
                        fieldRow(field.fact, value: field.value)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.dsSurface))
                Text("Tap a field to copy it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                Button {
                    let document = focused
                    onClose { onOpen(document) }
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
                    let document = focused
                    onClose { KeyDocuments.update { $0.remove(document.contentHash, kind: document.kind) } }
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

    /// The fields that have a value, in the document's order.
    private static func fields(of document: SourceDocument) -> [(fact: Fact, value: String)] {
        document.facts
            .filter { $0.status != .superseded }
            .sorted { ($0.key.sortOrder, $0.position) < ($1.key.sortOrder, $1.position) }
            .compactMap { fact in VaultReader.cardValue(fact).map { (fact, VaultReader.display($0, for: fact.key)) } }
    }

    private func fieldRow(_ fact: Fact, value: String) -> some View {
        let isCopied = copied == fact.persistentModelID
        return Button {
            VaultReader.copy(value, sensitive: fact.isSensitive)
            withAnimation(.snappy) { copied = fact.persistentModelID }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if copied == fact.persistentModelID { withAnimation(.snappy) { copied = nil } }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                if isCopied {
                    Label("Copied", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.dsTint)
                } else {
                    Text(fact.displayLabel).font(.footnote).foregroundStyle(.secondary)
                }
                Text(value)
                    .font(fact.isSensitive ? .dsFieldValue : .body)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isCopied ? Color.dsTintSoft : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCopied ? "\(fact.displayLabel) copied" : "\(fact.displayLabel), \(value)")
        .accessibilityHint("Copies the value.")
    }
}
