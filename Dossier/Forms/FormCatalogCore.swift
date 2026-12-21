import Foundation
import LocalAuthentication

/// Everything Dossier can fill into a form, compiled from your personal information, the details and
/// family your documents show, your address history and your trips. PDF forms, websites and AutoFill all
/// use it, so they never disagree.
nonisolated struct FormCatalog: Sendable {
    private(set) var entries: [FormEntry]

    init(entries: [FormEntry]) {
        self.entries = entries
    }

    func entry(_ id: String) -> FormEntry? { entries.first { $0.id == id } }

    /// The entries for a slot, first row first.
    func entries(slot: String) -> [FormEntry] {
        entries.filter { $0.slot == slot }.sorted { ($0.row ?? 0) < ($1.row ?? 0) }
    }

    /// Each slot once, with its label, for matching.
    var slots: [(slot: String, label: String)] {
        var seen = Set<String>()
        return entries.compactMap { seen.insert($0.slot).inserted ? ($0.slot, Self.slotLabel($0)) : nil }
    }

    /// Opens a value. Numbers need a context that passed Face ID.
    func value(of entry: FormEntry, context: LAContext?) -> String? {
        if entry.isSensitive {
            guard let context else { return nil }
            return try? Sealer.shared.openSensitive(entry.sealed, context: context)
        }
        return try? Sealer.shared.open(entry.sealed)
    }

    /// The row-free label: "Previous address · street" rather than "Previous address 2 · street".
    private static func slotLabel(_ entry: FormEntry) -> String { entry.label }

    /// Whether any value in `ids` needs Face ID.
    func needsFaceID(_ ids: some Sequence<String>) -> Bool {
        ids.contains { entry($0)?.isSensitive == true }
    }
}
