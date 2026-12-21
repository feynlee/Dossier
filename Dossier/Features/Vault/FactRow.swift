import SwiftUI

/// One field on the document page.
struct FactRow: View {
    let fact: Fact
    let reveal: RevealState
    var isSelected = false
    let onReveal: () -> Void
    var onConfirm: ((String?) -> Void)?
    var onEdit: (() -> Void)?
    var onCopy: (() -> Void)?

    private var value: String? { fact.isSensitive ? reveal.value(for: fact) : VaultReader.value(of: fact) }
    private var alternate: String? { fact.isSensitive ? reveal.alternate(for: fact) : VaultReader.alternate(of: fact, context: nil) }
    private var isConflict: Bool { fact.status == .needsReview && fact.check == .conflict }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(fact.displayLabel)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if fact.isSensitive {
                        MaskedValueView(masked: VaultReader.masked(fact), revealed: reveal.value(for: fact), onReveal: onReveal)
                    } else if !isConflict {
                        Text(value.map { VaultReader.display($0, for: fact.key) } ?? "—")
                            .font(fact.key.isMonospaced ? .dsFieldValue : .body)
                    }
                    status
                }
                Spacer(minLength: 0)
                if fact.cropRect != nil {
                    Image(systemName: isSelected ? "viewfinder.circle.fill" : "viewfinder")
                        .foregroundStyle(Color.dsTint)
                        .accessibilityLabel("Show where this was read")
                }
            }
            actions
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var status: some View {
        if isConflict {
            Label("Two readings differ. Which is right?", systemImage: "questionmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.dsBadgeNeutral)
        } else if fact.status == .needsReview {
            Label("Not sure · compare with the document", systemImage: "questionmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.dsBadgeNeutral)
        } else if fact.check == .userConfirmed {
            Label("Confirmed", systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// Buttons in the row: always for a field that needs a look, and for the selected field.
    @ViewBuilder
    private var actions: some View {
        if isConflict, let onConfirm {
            if let value, let alternate {
                VStack(spacing: 8) {
                    choice(value, source: "Read from the page", onConfirm: onConfirm)
                    choice(alternate, source: fact.document?.kind == .driversLicense ? "From the licence barcode" : "From the machine-readable zone", onConfirm: onConfirm)
                }
            } else {
                Button("Reveal Both Readings", systemImage: "faceid", action: onReveal)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        } else if fact.status == .needsReview, let onConfirm, let onEdit {
            HStack(spacing: 8) {
                Button("Edit", systemImage: "pencil", action: onEdit)
                    .buttonStyle(.bordered)
                Button("Looks Right", systemImage: "checkmark") { onConfirm(nil) }
                    .buttonStyle(.borderedProminent)
            }
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        } else if isSelected, let onEdit {
            HStack(spacing: 8) {
                Button("Edit", systemImage: "pencil", action: onEdit)
                if let onCopy, value != nil {
                    Button("Copy", systemImage: "doc.on.doc", action: onCopy)
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
    }

    private func choice(_ reading: String, source: String, onConfirm: @escaping (String?) -> Void) -> some View {
        Button {
            onConfirm(reading)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(VaultReader.display(reading, for: fact.key))
                    .font(fact.key.isMonospaced ? .dsFieldValue : .body)
                    .foregroundStyle(.primary)
                Text(source).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 10))
    }
}
