import SwiftUI

extension EnvironmentValues {
    /// The sources of the values, where a document grows from when you open it.
    @Entry var profileSources: Namespace.ID?
}

/// One value in Personal information. Tap it to copy it; the source on the right opens the document it comes
/// from. Press and hold it, or swipe it, to edit it.
struct ProfileRow: View {
    let item: ProfileItem
    let isCopied: Bool
    let actions: ProfileActions

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Large text needs the whole width, so the source goes below the value.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button { actions.tap(item) } label: {
                value
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .layoutPriority(1)
            .accessibilityValue(item.status)
            .accessibilityHint(item.needsChoice ? "Choose the right value" : "Copies the value")
            // "Copied" takes the source's place for a moment, so the value stays in view.
            if isCopied {
                CopiedLabel()
                    .fixedSize()
            } else {
                SourceButton(item: item) { actions.open($0, item) }
                    .fixedSize()
            }
        }
        .listRowBackground(isCopied ? Color.dsTintSoft : nil)
        .swipeActions {
            if item.key == nil {
                Button("Delete", systemImage: "trash", role: .destructive) { actions.deleting = item }
            }
            Button("Edit", systemImage: "pencil") { actions.edit(item) }
                .tint(Color.dsTintFill)
        }
        .contextMenu {
            if !item.needsChoice, item.value != nil {
                Button("Copy", systemImage: "doc.on.doc") { actions.tap(item) }
            }
            if let date = item.usDate {
                Button("Copy as \(date)", systemImage: "calendar") { actions.copyUSDate(of: item) }
            }
            SourceMenu(sources: item.sources) { actions.open($0, item) }
            Button("Edit", systemImage: "pencil") { actions.edit(item) }
            if item.key == nil {
                Button("Delete", systemImage: "trash", role: .destructive) { actions.deleting = item }
            }
        }
    }

    private var value: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.label).font(.footnote).foregroundStyle(.secondary)
            if item.needsChoice {
                Text("Choose the right value").foregroundStyle(Color.dsTint)
            } else if let value = item.value {
                FieldValueReader(value: value) { Text($0).font(item.isMonospaced ? .dsFieldValue : .body) }
            } else {
                Text("—").font(item.isMonospaced ? .dsFieldValue : .body)
            }
        }
        // A button centers the lines of a long value.
        .multilineTextAlignment(.leading)
        .padding(.vertical, 2)
    }
}

/// Where a value comes from, at the end of its row: "Passport" or "3 documents". One document opens straight
/// away; several open a menu to choose.
private struct SourceButton: View {
    let item: ProfileItem
    let open: (ProfileSource) -> Void

    @Environment(\.profileSources) private var sources

    var body: some View {
        if let sources {
            button.matchedTransitionSource(id: item.id, in: sources)
        } else {
            button
        }
    }

    @ViewBuilder private var button: some View {
        if item.sources.count == 1, let source = item.sources.first {
            Button { open(source) } label: { text }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open \(source.title)")
        } else if item.sources.count > 1 {
            Menu {
                SourceMenuItems(sources: item.sources, open: open)
            } label: { text }
            .buttonStyle(.borderless)
            .accessibilityLabel("Sources: \(item.sources.count) documents")
        } else if !item.sourceLabel.isEmpty {
            text
        }
    }

    private var text: some View {
        HStack(spacing: 4) {
            switch item.badge {
            case .agreed: Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.dsTint)
            case .question: Image(systemName: "questionmark.circle.fill").foregroundStyle(Color.dsBadgeNeutral)
            case nil: EmptyView()
            }
            Text(item.sourceLabel).lineLimit(1)
        }
        .font(.footnote)
        // The color, not the style: in a button the style is a faint tint, too dim to read in dark mode.
        .foregroundStyle(Color.secondary)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// "Open Source" in a row's press-and-hold menu.
private struct SourceMenu: View {
    let sources: [ProfileSource]
    let open: (ProfileSource) -> Void

    var body: some View {
        if sources.count == 1, let source = sources.first {
            Button("Open \(source.title)", systemImage: source.symbol) { open(source) }
        } else if sources.count > 1 {
            Menu("Open Source", systemImage: "doc.on.doc") {
                SourceMenuItems(sources: sources, open: open)
            }
        }
    }
}

/// Each document with what it says, so you can tell them apart before opening one.
private struct SourceMenuItems: View {
    let sources: [ProfileSource]
    let open: (ProfileSource) -> Void

    var body: some View {
        let agreeing = sources.filter(\.agrees), other = sources.filter { !$0.agrees }
        Section(other.isEmpty ? "Open the document that shows it" : "Show this value") {
            ForEach(agreeing) { row($0) }
        }
        if !other.isEmpty {
            Section("Show something else") {
                ForEach(other) { row($0) }
            }
        }
    }

    private func row(_ source: ProfileSource) -> some View {
        Button { open(source) } label: {
            Text(source.title)
            if let note = source.note { Text(note) }
            Image(systemName: source.symbol)
        }
    }
}

/// "Copied" with a checkmark, in place of a row's source for a moment.
private struct CopiedLabel: View {
    var body: some View {
        // Not a Label: at the end of a row that one wraps, and the row jumps.
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
            Text("Copied").lineLimit(1)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color.dsTint)
        .frame(minHeight: 44)
        .transition(.opacity)
    }
}
