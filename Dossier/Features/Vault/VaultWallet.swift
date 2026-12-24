import SwiftUI

// MARK: Category colors

/// Each category has its own color and symbol, so you can tell the folders apart at a glance. Settings ›
/// Categories uses the same style. Ended documents still use the muted gray tile.
struct CategoryStyle: Equatable {
    /// For text and symbols: darker in light mode, lighter in dark mode.
    let tint: Color
    /// The inside of its folder, and its icon tiles.
    let soft: Color
    /// The front of its folder, which has white text in light and in dark mode.
    let flap: Color
    let symbol: String

    /// The 14 default categories. Old names (Housing, Tax and money) keep their colors until documents move.
    /// Each style is made once: two colors that are made apart are never equal, and a tile with new colors is
    /// drawn again.
    private static let styles: [String: CategoryStyle] = {
        let money = style(0x1F5FB8, 0x7FB2FF, 0xE1ECFA, 0x1D2F4A, "banknote")
        let home = style(0x2F6B3A, 0x7BD88F, 0xE2F1E4, 0x1C3A22, "house")
        return [
            "Identity": style(0x4B45C6, 0x8E8BFF, 0xE9E9F8, 0x29284D, "person.text.rectangle"),
            "Immigration": style(0x0B6F7A, 0x5AC8D8, 0xDDF1F2, 0x173A3E, "globe"),
            "Health": style(0xB0234F, 0xFF7EA3, 0xFBE4EB, 0x45202D, "heart.text.square"),
            "Insurance": style(0x6A4FB0, 0xB9A2FF, 0xECE6F8, 0x2F2650, "umbrella"),
            "Money": money, "Tax and money": money,
            "Taxes": style(0x5B6B12, 0xC3D66B, 0xEEF2D9, 0x2E3414, "percent"),
            "Home": home, "Housing": home,
            "Vehicles": style(0x4A5A6A, 0xA9B8C8, 0xE5E9EE, 0x2A3038, "car"),
            "Work": style(0x8A5A00, 0xF0C060, 0xF6EBD6, 0x3D3018, "briefcase"),
            "Education": style(0x9B3FA0, 0xE59BEA, 0xF5E3F5, 0x40214A, "graduationcap"),
            "Legal": style(0x6B4E3D, 0xD2B29C, 0xF0E8E2, 0x3A2C23, "building.columns"),
            "Purchases": style(0xA03A5F, 0xF59BBE, 0xF8E4EC, 0x442330, "bag"),
            "Travel": style(0x0A7EA4, 0x6CCBF0, 0xDCEFF7, 0x15384A, "airplane"),
            "Other": style(0x6E6E73, 0xAEAEB2, 0xEDEDF0, 0x2C2C2E, "tray"),
        ]
    }()

    static func of(_ category: String) -> CategoryStyle { styles[category] ?? custom(category) }

    /// A category you added gets one of the palette's colors, picked from its name so it stays the same.
    private static func custom(_ category: String) -> CategoryStyle {
        let palette = ["Identity", "Immigration", "Health", "Insurance", "Money", "Taxes", "Home", "Vehicles", "Work", "Education", "Legal", "Purchases", "Travel"]
        let index = category.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % palette.count
        let base = of(palette[index])
        return CategoryStyle(tint: base.tint, soft: base.soft, flap: base.flap, symbol: "folder")
    }

    private static func style(_ tint: UInt32, _ tintDark: UInt32, _ soft: UInt32, _ softDark: UInt32, _ symbol: String) -> CategoryStyle {
        CategoryStyle(
            tint: Color(light: tint, dark: tintDark), soft: Color(light: soft, dark: softDark), flap: Color(light: tint, dark: tint), symbol: symbol
        )
    }
}

// MARK: Key documents

/// Which documents are Key documents (the card stack at the top of the Vault) and in what order. IDs in
/// use are added on their own; you can pin other documents, take an ID out, and reorder the stack.
/// Payment, loyalty and insurance cards are never added on their own: Dossier holds documents, not cards
/// for Apple Wallet. Stored as JSON in UserDefaults under `storageKey`, so a view that reads it with
/// `@AppStorage(KeyDocuments.storageKey)` updates when it changes.
nonisolated struct KeyDocuments: Codable, Equatable, Sendable {
    /// Content hashes of documents you added yourself.
    var pinned: [String] = []
    /// Content hashes of IDs you took out of the stack.
    var hidden: [String] = []
    /// Content hashes in stack order, top of the screen first. The last card is the one drawn whole.
    /// Key documents not listed here go after these, so a new ID shows in front.
    var order: [String] = []

    static let storageKey = "keyDocuments"

    /// Kinds that become Key documents on their own while they're in use. Back to front.
    static let automaticKinds: [DocumentKind] = [.visa, .employmentAuthorization, .greenCard, .stateID, .driversLicense, .passport]

    init() {}

    init(json: String) {
        self = (try? JSONDecoder().decode(KeyDocuments.self, from: Data(json.utf8))) ?? KeyDocuments()
    }

    var json: String {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The saved list.
    static var current: KeyDocuments {
        KeyDocuments(json: UserDefaults.standard.string(forKey: storageKey) ?? "")
    }

    /// Changes the saved list.
    static func update(_ change: (inout KeyDocuments) -> Void) {
        var list = current
        change(&list)
        UserDefaults.standard.set(list.json, forKey: storageKey)
    }

    /// Whether a document is a Key document: pinned, or an ID in use that you didn't take out.
    func contains(hash: String, kind: DocumentKind, isInUse: Bool) -> Bool {
        if pinned.contains(hash) { return true }
        return Self.automaticKinds.contains(kind) && isInUse && !hidden.contains(hash)
    }

    /// Whether a document can be a Key document, in use or not.
    func canContain(hash: String, kind: DocumentKind) -> Bool {
        Self.automaticKinds.contains(kind) || pinned.contains(hash)
    }

    /// Adds a document to the stack, in front.
    mutating func add(_ hash: String) {
        hidden.removeAll { $0 == hash }
        if !pinned.contains(hash) { pinned.append(hash) }
        order.removeAll { $0 == hash }
        order.append(hash)
    }

    /// Takes a document out of the stack. An ID stays out until you add it again.
    mutating func remove(_ hash: String, kind: DocumentKind) {
        pinned.removeAll { $0 == hash }
        order.removeAll { $0 == hash }
        if Self.automaticKinds.contains(kind), !hidden.contains(hash) { hidden.append(hash) }
    }

    /// Whether the list names this content hash at all.
    func mentions(_ hash: String) -> Bool {
        pinned.contains(hash) || hidden.contains(hash) || order.contains(hash)
    }

    /// A document's file changed, so its content hash did: keep it pinned, taken out and in place.
    mutating func rename(_ old: String, to new: String) {
        pinned = pinned.map { $0 == old ? new : $0 }
        hidden = hidden.map { $0 == old ? new : $0 }
        order = order.map { $0 == old ? new : $0 }
    }

    /// Saves the stack's order as shown, top of the screen first.
    mutating func reorder(_ hashes: [String]) {
        order = hashes
    }

    /// Key documents, top of the screen first: in your order, then the rest by kind and person.
    func sorted<Item>(_ items: [Item], hash: (Item) -> String, kind: (Item) -> DocumentKind, person: (Item) -> String) -> [Item] {
        items.sorted { a, b in
            let x = order.firstIndex(of: hash(a)) ?? Int.max, y = order.firstIndex(of: hash(b)) ?? Int.max
            if x != y { return x < y }
            let p = Self.automaticKinds.firstIndex(of: kind(a)) ?? -1, q = Self.automaticKinds.firstIndex(of: kind(b)) ?? -1
            if p != q { return p < q }
            return person(a).localizedStandardCompare(person(b)) == .orderedDescending
        }
    }
}

// MARK: Wallet

/// Which Key documents are in the deck. IDs that expired or were renewed leave it and stay in their folders.
enum WalletStack {
    /// The Key documents among these, top of the screen first.
    static func cards(_ documents: [SourceDocument], keys: KeyDocuments, status: (SourceDocument) -> DocumentLifecycle.Status) -> [SourceDocument] {
        let chosen = documents.filter {
            $0.hasBeenRead && keys.contains(hash: $0.contentHash, kind: $0.kind, isInUse: !status($0).isEnded)
        }
        return keys.sorted(chosen, hash: { $0.contentHash }, kind: { $0.kind }, person: { $0.libraryPerson ?? "" })
    }
}

/// One Key document as a card: its type, whose it is and its number in the top row, which shows above the next card.
/// Below that, a picture of the document, the number again in large, the name and the date it expires.
struct WalletCard: View {
    let card: VaultCard
    /// No other card lies on it. The lower part shows then, so the top row doesn't say the same.
    let isFront: Bool
    /// Its lower part shows. Without it, a card that comes out from behind another one is plain, so you never see half
    /// a picture or half a line between two cards.
    var showsDetails = true
    /// The height of the top row: what shows above the next card.
    let peek: CGFloat

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topRow
            HStack(alignment: .top, spacing: 14) {
                // Large text needs the whole width.
                if !typeSize.isAccessibilitySize {
                    PaperPicture(source: card.picture, size: .card, symbol: card.kind.symbol, showsNumber: card.showsNumber, cornerRadius: 6)
                        .frame(width: 106, height: 67)
                }
                details
            }
            .padding(.horizontal, 16)
            // Behind the papers of the first folder in a search, when only the top row shows.
            .padding(.top, 12)
            .opacity(showsDetails ? 1 : 0)
            // At once when you lift the card, and slowly when the next one comes over it.
            .transaction(value: showsDetails) { if showsDetails { $0.animation = nil } }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            // The shadow is the shape's own: it looks the same as one of the whole card, and the card's text
            // doesn't have to be drawn again to make it.
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(WalletColors.card(card.kind).shadow(.drop(color: .black.opacity(0.2), radius: 7, y: 3)).shadow(.inner(color: .white.opacity(0.26), radius: 0.5, y: 1)))
        }
        // One layer that moves as a whole. Else each text and the shadow is drawn again in every frame of a movement.
        .compositingGroup()
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var topRow: some View {
        // Large text only has room for the name. The number and the date are in the lower part.
        let isLarge = typeSize.isAccessibilitySize
        return HStack(spacing: 8) {
            Text(card.title)
                .font(.headline)
                .lineLimit(1)
                // Whose it is comes last.
                .minimumScaleFactor(isLarge ? 0.6 : 0.85)
            Spacer(minLength: 4)
            ZStack(alignment: .trailing) {
                HStack(spacing: 7) {
                    if card.isExpiring {
                        Image(systemName: "clock")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(WalletColors.expiringSymbol)
                            .accessibilityLabel("Expires soon")
                    }
                    if let number = card.number, !isLarge {
                        FieldValueReader(value: number) { number in
                            Text(number)
                                .font(.system(.subheadline, design: .monospaced).weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
                .opacity(isFront && !isLarge ? 0 : 1)
                .accessibilityHidden(isFront && !isLarge)
                if card.isExpiring, let expires = card.expires, !isLarge {
                    Label("Expires \(expires)", systemImage: "clock")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(WalletColors.expiringText)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 24)
                        .background(.white, in: Capsule())
                        .lineLimit(1)
                        .opacity(isFront ? 1 : 0)
                        .accessibilityHidden(!isFront)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: peek)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let number = card.number {
                FieldValueReader(value: number) { number in
                    field("Number", number, font: .system(.title3, design: .monospaced).weight(.semibold))
                }
            }
            HStack(alignment: .top, spacing: 18) {
                field("Name", card.holder ?? "—", font: .subheadline.weight(.medium))
                field("Expires", card.expires ?? "—", font: .subheadline.weight(.medium))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Else VoiceOver says the number of the top row.
        .accessibilityHidden(!isFront && !typeSize.isAccessibilitySize)
    }

    private func field(_ label: String, _ value: String, font: Font) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption).opacity(0.86)
            Text(value).font(font).lineLimit(1).minimumScaleFactor(typeSize.isAccessibilitySize ? 0.45 : 0.6)
        }
    }
}

/// The deck's own colors, each made once (see `CategoryStyle`).
enum WalletColors {
    static let expiringText = Color(light: 0xA84B00, dark: 0xA84B00)
    static let expiringSymbol = Color(light: 0xFFC46B, dark: 0xFFC46B)
    private static let passport = Color(light: 0x1E2A55, dark: 0x2A3A70)
    private static let status = Color(light: 0x0B6F7A, dark: 0x0E7C86)
    private static let other = Color(light: 0x4B45C6, dark: 0x5E5CE6)

    static func card(_ kind: DocumentKind) -> Color {
        switch kind {
        case .passport: passport
        case .greenCard, .employmentAuthorization, .visa: status
        default: other
        }
    }
}

extension SourceDocument {
    /// Read, or being read again with what was read before: a card stays in the stack meanwhile, so the
    /// Vault doesn't jump while documents are read again.
    var hasBeenRead: Bool { isReady || (!facts.isEmpty && state != .failed && state != .awaitingDecision) }

    /// The status from this document alone, without its renewals.
    var lifecycleStatus: DocumentLifecycle.Status { lifecycleEntry.status }
}

/// The text on a wallet card, kept apart from the views so tests can check it.
nonisolated enum WalletText {
    static func title(kind: String, person: String?) -> String {
        guard let person = person?.trimmingCharacters(in: .whitespaces), !person.isEmpty else { return kind }
        return "\(kind) · \(person)"
    }

    static func name(given: String?, surname: String?) -> String? {
        let parts = [given, surname].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
