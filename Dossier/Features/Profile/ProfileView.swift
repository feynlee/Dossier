import SwiftData
import SwiftUI

/// Your personal information, compiled from all your documents. Each row shows the value in full, numbers too
/// while Dossier is unlocked. Tap a value to copy it; the source on the right opens the document it comes from
/// (or, when several show it, lets you choose one). Press and hold a value, or swipe it, to edit it.
struct ProfileView: View {
    /// "Personal" as a tab; "Personal information" when the Vault opens it.
    var title = "Personal information"
    /// The line under the title. When there's none, the tip is under the first section instead.
    var subtitle: String? = nil
    /// Opens a document that shows this value, on its field when there is one.
    var open: (ProfileSource, ProfileItem) -> Void = { _, _ in }

    @Environment(\.modelContext) private var modelContext
    @State private var maker = ProfilePageMaker()
    @State private var actions = ProfileActions()
    /// Grows with each save.
    @State private var saves = 0

    var body: some View {
        ProfileList(page: maker.page, showsTip: subtitle == nil, actions: actions)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .modifier(Subtitle(text: subtitle))
            .modifier(CopyFeedback(actions: actions))
            .modifier(ProfileEditors(maker: maker, actions: actions))
            .onAppear { actions.open = open }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves += 1 }
            .task(id: saves) { await maker.update(in: modelContext) }
    }
}

private struct ProfileList: View {
    let page: ProfilePage
    let showsTip: Bool
    let actions: ProfileActions

    var body: some View {
        let copied = actions.copiedRow
        List {
            ForEach(page.standard) { group in
                Section {
                    rows(group.items, copied: copied)
                } header: {
                    Text(group.title)
                } footer: {
                    if showsTip, group.id == page.standard.first?.id {
                        Text("Tap a value to copy it. The source on the right opens the document.")
                    }
                }
            }
            if !page.more.isEmpty {
                Section {
                    rows(page.more, copied: copied)
                } header: {
                    Text("More about you")
                } footer: {
                    Text("Other details your documents show, kept for filling in forms.")
                }
            }
            ForEach(page.family) { person in
                Section {
                    rows(person.items, copied: copied)
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        if person.id == page.family.first?.id {
                            Text("Family").font(.headline).foregroundStyle(.primary).textCase(nil).padding(.top, 8)
                        }
                        Text(person.title)
                    }
                }
            }
            // Only when the unlock can't open numbers: the app lock is off, or you unlocked with the passcode.
            if page.hasNumbers, actions.unlocked.context == nil {
                Section {
                    Button("Show numbers with Face ID", systemImage: "faceid") { actions.unlocked.unlock() }
                }
            }
        }
    }

    private func rows(_ items: [ProfileItem], copied: ProfileItem.ID?) -> some View {
        ForEach(items) { ProfileRow(item: $0, isCopied: $0.id == copied, actions: actions) }
    }
}

/// The sheets and the question for changing a value.
private struct ProfileEditors: ViewModifier {
    let maker: ProfilePageMaker
    @Bindable var actions: ProfileActions

    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content
            .sheet(item: $actions.editing) { key in
                if let item = maker.page.item(key) {
                    ProfileEditSheet(item: item, key: key, unlocked: actions.unlocked)
                }
            }
            .sheet(isPresented: Binding(get: { actions.editingDetail != nil }, set: { if !$0 { actions.editingDetail = nil } })) {
                if let editing = actions.editingDetail, let fact = maker.facts(of: editing.item).first {
                    FactEditSheet(fact: fact, value: editing.value) { value in
                        // The value you set applies to every document that shows this detail.
                        for fact in maker.facts(of: editing.item) { FactEditor.confirm(fact, value: value, context: modelContext) }
                    }
                }
            }
            .confirmationDialog(
                "Delete \(actions.deleting?.label.lowercased() ?? "this detail")?",
                isPresented: Binding(get: { actions.deleting != nil }, set: { if !$0 { actions.deleting = nil } }),
                titleVisibility: .visible,
                presenting: actions.deleting
            ) { item in
                Button("Delete", role: .destructive) { delete(item) }
            } message: { item in
                Text(item.deletionNote)
            }
    }

    /// Deletes the detail from every document that shows it, so reading them again doesn't bring it back.
    private func delete(_ item: ProfileItem) {
        for fact in maker.facts(of: item) {
            if let document = fact.document, !document.dismissedFields.contains(fact.fieldID) {
                document.dismissedFields.append(fact.fieldID)
            }
            modelContext.delete(fact)
        }
        try? modelContext.save()
    }
}

/// What you feel and see for a moment after a copy.
private struct CopyFeedback: ViewModifier {
    let actions: ProfileActions

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.success, trigger: actions.copyCount)
            .task(id: actions.copyCount) { await actions.fadeCopyNote() }
            .overlay(alignment: .bottom) {
                if let note = actions.copyNote {
                    CopyToast(note: note)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
    }
}

/// The line under the title, when there is one.
private struct Subtitle: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text {
            content.navigationSubtitle(text)
        } else {
            content
        }
    }
}

/// "Given names copied", for a moment at the bottom of the screen.
private struct CopyToast: View {
    let note: ProfileActions.CopyNote

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(Color.dsTint)
            VStack(alignment: .leading, spacing: 1) {
                Text(note.title).font(.subheadline.weight(.semibold))
                if note.clears {
                    Text("Clears from the clipboard in 1 min").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(.regularMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

extension ProfileKey: Identifiable {
    var id: String { rawValue }
}
