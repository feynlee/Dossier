import SwiftUI

/// The answer on top of a search: the value, large and ready to copy, and the document it's from. Up to three other
/// facts go under it.
///
/// Numbers show as everywhere in Dossier. With "Face ID for each screen" on, the values wait for a check, because the
/// documents they're from do too.
struct VaultAnswerCard: View {
    let answer: VaultAnswer
    /// A tap on a fact's document.
    let onOpen: (VaultFact) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(ScreenCheck.settingKey) private var asksFirst = false
    @State private var hasPassed = false
    @State private var unlocked = UnlockState()
    @State private var copied: VaultFact.ID?
    @State private var copyCount = 0

    /// The values wait for Face ID.
    private var isHidden: Bool { asksFirst && !hasPassed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            main(answer.main)
            Divider().padding(.leading, 18)
            source(answer.main)
            ForEach(answer.others) { fact in
                Divider().padding(.leading, 18)
                other(fact)
            }
        }
        .buttonStyle(.plain)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentTransition(.opacity)
        .sensoryFeedback(.success, trigger: copyCount)
        .alert("Couldn’t open this number", isPresented: Binding(get: { unlocked.error != nil }, set: { if !$0 { unlocked.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(unlocked.error ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search answer")
        .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
    }

    // MARK: Parts

    private func main(_ fact: VaultFact) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(fact.label).font(.footnote).foregroundStyle(.secondary)
                value(of: fact)
                    .font(fact.isCode ? .system(.title3, design: .monospaced).weight(.bold) : .title3.weight(.semibold))
                if let detail = fact.detail, !isHidden { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                if let doubt = fact.doubt {
                    Label(doubt == .notSure ? "Check this in the document" : "Your documents don’t agree on this", systemImage: "questionmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Color.dsWarning)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            copyButton(fact)
        }
        .padding(18)
    }

    private func copyButton(_ fact: VaultFact) -> some View {
        let isCopied = copied == fact.id
        return Button { copy(fact) } label: {
            ZStack {
                // Both, so the button keeps its width.
                Label("Copied", systemImage: "checkmark").opacity(isCopied ? 1 : 0)
                Label(isHidden ? "Show" : "Copy", systemImage: isHidden ? "faceid" : "doc.on.doc").opacity(isCopied ? 0 : 1)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isCopied ? Color.white : Color.dsTint)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isCopied ? Color.dsTintFill : Color.dsTintSoft, in: Capsule())
            .contentShape(Rectangle().inset(by: -6))
        }
        .fixedSize()
        .accessibilityLabel(isCopied ? "Copied" : isHidden ? "Show \(fact.label)" : "Copy \(fact.label)")
        .accessibilityIdentifier("copy answer")
    }

    /// The document it's from. A tap opens it at this field.
    @ViewBuilder private func source(_ fact: VaultFact) -> some View {
        // What you wrote in Personal information has no document.
        let isEdited = fact.source.kind == .addedByYou
        let label = HStack(spacing: 10) {
            CardMark(symbol: isEdited ? "pencil" : fact.source.kind.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(fact.sourceLabel).font(.subheadline)
                if let ended = fact.ended {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark.circle").accessibilityHidden(true)
                        Text(ended)
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.dsExpired)
                }
            }
            Spacer(minLength: 8)
            if !isEdited { chevron }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        if isEdited {
            label.accessibilityElement(children: .combine)
        } else {
            Button { onOpen(fact) } label: { label }
                .accessibilityHint("Opens the document at this field")
                .accessibilityIdentifier("open answer")
        }
    }

    private func other(_ fact: VaultFact) -> some View {
        HStack(spacing: 4) {
            Button { onOpen(fact) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.label).font(.footnote).foregroundStyle(.secondary)
                    value(of: fact)
                        .font(fact.isCode ? .system(.subheadline, design: .monospaced).weight(.medium) : .subheadline.weight(.medium))
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(fact.source.kind == .addedByYou)
            .accessibilityHint("Opens the document at this field")
            Button { copy(fact) } label: {
                Image(systemName: copied == fact.id ? "checkmark.circle.fill" : isHidden ? "faceid" : "doc.on.doc")
                    .font(.subheadline)
                    .foregroundStyle(Color.dsTint)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(copied == fact.id ? "Copied" : isHidden ? "Show \(fact.label)" : "Copy \(fact.label)")
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
    }

    @ViewBuilder private func value(of fact: VaultFact) -> some View {
        if isHidden {
            Text("••••••").accessibilityLabel("Hidden")
        } else {
            FieldValueReader(value: fact.number.map(FieldValue.number) ?? .text(fact.text ?? "")) { Text($0) }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    // MARK: Copying

    private func copy(_ fact: VaultFact) {
        guard !isHidden else {
            Task {
                guard await ScreenCheck.pass(reason: "Show what you searched for") else { return }
                withAnimation(.snappy) { hasPassed = true }
            }
            return
        }
        if let number = fact.number {
            unlocked.open(number) { copied($0, of: fact, clears: true) }
        } else if let text = fact.text {
            copied(text, of: fact, clears: false)
        }
    }

    private func copied(_ value: String, of fact: VaultFact, clears: Bool) {
        VaultReader.copy(value, sensitive: clears)
        copyCount += 1
        withAnimation(.snappy) { copied = fact.id }
        let count = copyCount
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if count == copyCount { withAnimation(.snappy) { copied = nil } }
        }
    }
}

/// A small card in the app's color, in front of the name of a document.
private struct CardMark: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 21)
            .background(Color.dsTintFill.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The answer as the first section of the list of what a search found.
struct VaultAnswerSection: View {
    let answers: VaultAnswers
    let onOpen: (VaultRoute) -> Void

    var body: some View {
        if let answer = answers.answer {
            Section {
                VaultAnswerCard(answer: answer) { fact in
                    if let route = answers.route(to: fact) { onOpen(route) }
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }
}

#Preview {
    let passport = KnowledgeSource(documentID: "passport", title: "Passport", kind: .passport)
    List {
        VaultAnswerCard(answer: VaultAnswer(
            main: VaultFact(id: "1", name: "Passport expires", label: "Passport expires · Li", text: "14 Mar 2029", detail: "In 2 years", isCode: true, person: "Li", source: passport, sourceLabel: "Passport · Li", field: "expiryDate", factID: nil),
            others: [VaultFact(id: "2", name: "Passport expires", label: "Passport expires · Mei", text: "2 Apr 2019", isCode: true, person: "Mei", source: passport, sourceLabel: "Passport · Mei", ended: "Expired 2 Apr 2019", field: "expiryDate", factID: nil)]
        )) { _ in }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
    }
}
