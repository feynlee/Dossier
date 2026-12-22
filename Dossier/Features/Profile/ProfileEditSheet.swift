import SwiftData
import SwiftUI

/// Edit a value, or choose between documents that disagree.
struct ProfileEditSheet: View {
    let item: ProfileItem
    let key: ProfileKey
    let unlocked: UnlockState

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var date = Date.now
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if !item.choices.isEmpty, !item.isEdited {
                    Section {
                        ForEach(item.choices) { choice in
                            Button {
                                choose(choice)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Group {
                                        if let value = choice.value {
                                            FieldValueReader(value: value) { Text($0) }
                                        } else {
                                            Text("—")
                                        }
                                    }
                                    .font(item.isMonospaced ? .dsFieldValue : .body)
                                    Text(choice.sources).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    } header: {
                        Text("Your documents disagree")
                    } footer: {
                        Text("Choose the value that’s right. Dossier uses it everywhere, including forms and Siri.")
                    }
                }

                Section {
                    if key.isDate {
                        DatePicker(key.label, selection: $date, displayedComponents: .date)
                            // Dates are stored as calendar days at midnight UTC.
                            .environment(\.timeZone, .gmt)
                    } else {
                        TextField(key.label, text: $text, axis: .vertical)
                            .font(key.isSensitive ? .dsFieldValue : .body)
                            .textInputAutocapitalization(key == .currentAddress ? .words : .characters)
                    }
                } header: {
                    Text(item.choices.isEmpty ? "Value" : "Or enter it yourself")
                } footer: {
                    Text(item.status)
                }

                if item.isEdited {
                    Section {
                        Button("Use the value from your documents", role: .destructive) {
                            try? Profile.removeOverride(for: key, in: modelContext)
                            dismiss()
                        }
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Color.dsWarning)
                }
            }
            .navigationTitle(key.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private func load() {
        switch item.value {
        case .number(let number): unlocked.open(number) { text = $0 }
        case _ where key.isDate: date = item.stored.flatMap(SimpleDate.init(iso:))?.date ?? .now
        default: text = item.stored ?? ""
        }
    }

    private func choose(_ choice: ProfileItem.Choice) {
        if case .number(let number) = choice.value {
            unlocked.open(number) { save($0) }
        } else if let value = choice.stored {
            save(value)
        }
    }

    private func save() {
        let value = key.isDate ? SimpleDate(date).iso : text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        save(value)
    }

    private func save(_ value: String) {
        do {
            try Profile.setOverride(value, for: key, in: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
