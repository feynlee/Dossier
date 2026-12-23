import SwiftData
import SwiftUI

/// Correcting a value. Dates get a date picker; the line it was read from is shown for comparison.
struct FactEditSheet: View {
    let fact: Fact
    let value: String
    var showsCrop = true
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var date = Date.now

    private var usesDatePicker: Bool {
        (fact.key.isDate && (value.isEmpty || SimpleDate(iso: value) != nil)) || (fact.key == .detail && SimpleDate(iso: value) != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                if showsCrop, let rect = fact.cropRect, let page = fact.cropPage, let document = fact.document, document.bookmark != nil {
                    Section("On the document") {
                        SourceCropView(bookmark: document.bookmark, fileName: document.fileName, page: page, rect: rect)
                    }
                }
                Section {
                    if usesDatePicker {
                        DatePicker(fact.displayLabel, selection: $date, displayedComponents: .date)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            // Dates are stored as calendar days at midnight UTC.
                            .environment(\.timeZone, .gmt)
                            .frame(maxWidth: .infinity)
                    } else {
                        TextField(fact.displayLabel, text: $text, axis: .vertical)
                            .font(fact.key.isMonospaced ? .dsFieldValue : .body)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text(fact.displayLabel)
                } footer: {
                    if SharedConfirmation.sharedKey(for: fact.key) != nil {
                        Text("Saving confirms it. The same value on your other documents is confirmed too.")
                    } else {
                        Text("Saving confirms it.")
                    }
                }
            }
            .navigationTitle("Edit \(fact.displayLabel)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(usesDatePicker ? SimpleDate(utc: date).iso : text.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .disabled(!usesDatePicker && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                text = value
                if let parsed = SimpleDate(iso: value) { date = parsed.date }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Confirming or correcting a fact from a document.
enum FactEditor {
    /// Confirms a fact, correcting it to `value` when given, then confirms the same reading on your other
    /// documents. Returns the titles of the documents that were also confirmed.
    @discardableResult
    static func confirm(_ fact: Fact, value: String?, context: ModelContext) -> [String] {
        if let value, !value.isEmpty {
            let normalized = Verifier.normalizedValue(value, for: fact.key)
            if let sealed = try? Sealer.shared.seal(normalized, sensitive: fact.isSensitive) {
                fact.sealedValue = sealed
                if fact.isSensitive { VaultReader.keep(number: normalized, for: sealed) }
            }
            if fact.isSensitive { fact.sealedHint = try? Sealer.shared.seal(Verifier.hint(normalized), sensitive: false) }
            if let profileKey = ProfileKey.allCases.first(where: { $0.factKey == fact.key }), profileKey.isSensitive {
                fact.fingerprint = try? Sealer.shared.fingerprint(Reconciler.normalize(normalized, for: profileKey))
            }
            if fact.key.isDate, fact.key != .dateOfBirth { fact.plainDate = SimpleDate(iso: normalized)?.date }
        }
        markConfirmed(fact)
        try? context.save()
        return SharedConfirmation.share(from: fact, context: context)
    }

    static func markConfirmed(_ fact: Fact) {
        fact.sealedAlternate = nil
        fact.status = .verified
        fact.check = .userConfirmed
    }
}
