import SwiftUI

/// One field on a document's page: its name, its value and a button to copy it. A tap on the field opens it: the
/// strip of the page it was read from, and what you can do with it.
struct FactRow: View {
    let field: DocumentField
    let reveal: RevealState
    /// The document's file, for the strip. Nil without one.
    let file: PagePictures.Source?
    var isOpen = false
    /// It was copied a moment ago.
    var isCopied = false
    /// You came to this field from another screen.
    var isMarked = false
    let onOpen: () -> Void
    let onReveal: () -> Void
    let onConfirm: (String?) -> Void
    let onEdit: () -> Void
    let onCopy: () -> Void
    /// Opens the file at the field's place.
    let onShowPage: () -> Void

    private var value: String? { field.isNumber ? reveal.value(for: field) : field.value }
    private var alternate: String? { field.isNumber ? reveal.alternate(for: field) : field.alternate }
    /// A number that needs Face ID first.
    private var isHidden: Bool { field.isNumber && value == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button { if isHidden { onReveal() } else { onOpen() } } label: { text }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isCopied ? "\(field.label) copied" : "\(field.label), \(spoken)")
                    .accessibilityHint(isHidden ? "Shows it with \(AppLock.methodName)." : isOpen ? "Closes the field." : "Shows where it was read, and what you can do with it.")
                    .accessibilityAddTraits(isOpen ? .isSelected : [])
                if !field.isConflict { copyButton }
            }
            if field.isConflict || field.needsReview {
                review.padding(.trailing, 10).padding(.bottom, 10)
            }
            if isOpen {
                details
                    .padding(.trailing, 10)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(isMarked ? Color.dsTintSoft : .clear)
        .clipped()
    }

    private var spoken: String {
        if isHidden { return "hidden number" }
        if field.isConflict { return "two readings differ" }
        return [value.map { VaultReader.display($0, for: field.key) } ?? "no value", field.needsReview ? "not sure" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Parts

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if isCopied {
                    Image(systemName: "checkmark.circle.fill")
                    Text("Copied")
                } else {
                    Text(field.label)
                }
            }
            .font(isCopied ? .footnote.weight(.semibold) : .footnote)
            .foregroundStyle(isCopied ? Color.dsTint : .secondary)
            if !field.isConflict {
                Text(value.map { VaultReader.display($0, for: field.key) } ?? field.masked ?? "—")
                    .font(field.key.isMonospaced || field.isNumber ? .dsFieldValue : .body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
            }
            status
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var status: some View {
        if field.isConflict {
            Label("Two readings differ. Which is right?", systemImage: "questionmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.dsBadgeNeutral)
        } else if field.needsReview {
            Label("Not sure. Compare it with the document.", systemImage: "questionmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.dsBadgeNeutral)
        } else if field.check == .userConfirmed, isOpen {
            Label("Confirmed", systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var copyButton: some View {
        Button { if isHidden { onReveal() } else { onCopy() } } label: {
            Image(systemName: isHidden ? "faceid" : isCopied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 17))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(Color.dsTint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isHidden && value == nil)
        .accessibilityLabel(isHidden ? "Show \(field.label)" : "Copy \(field.label)")
        .accessibilityIdentifier("copy \(field.label)")
    }

    /// A field that Dossier isn't sure about always shows its buttons.
    @ViewBuilder private var review: some View {
        if field.isConflict {
            if let value, let alternate {
                VStack(spacing: 8) {
                    choice(value, source: "Read from the page")
                    choice(alternate, source: field.alternateSource)
                }
            } else {
                Button("Show Both Readings", systemImage: "faceid", action: onReveal)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        } else {
            HStack(spacing: 8) {
                if !isOpen { Button("Edit", systemImage: "pencil", action: onEdit).buttonStyle(.bordered) }
                Button("Looks Right", systemImage: "checkmark") { onConfirm(nil) }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.dsTintFill)
            }
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
    }

    private func choice(_ reading: String, source: String) -> some View {
        Button {
            onConfirm(reading)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(VaultReader.display(reading, for: field.key))
                    .font(field.key.isMonospaced ? .dsFieldValue : .body)
                    .foregroundStyle(.primary)
                Text(source).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 10))
    }

    /// Where it was read, and what you can do with it.
    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let file, let spot = field.spot {
                Button(action: onShowPage) { PageStrip(source: file, spot: spot) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("The line on page \(spot.page) that this was read from")
                    .accessibilityHint("Opens the page at this line.")
            }
            HStack(spacing: 8) {
                if file != nil, field.spot != nil {
                    Button("Show on Page", systemImage: "viewfinder", action: onShowPage)
                }
                Button("Edit", systemImage: "pencil", action: onEdit)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
    }
}

/// The strip of a page around one line. It shows at once from the picture of the first page, and then sharp from the
/// file itself.
struct PageStrip: View {
    let source: PagePictures.Source
    let spot: PageSpot

    @State private var image: UIImage?
    @State private var isMissing = false
    /// Counts the times Dossier locked while this was on screen.
    @State private var locks = 0

    private struct Request: Equatable {
        var spot: PageSpot
        var locks: Int
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if !isMissing {
                // About as tall as one line of a page.
                Color.white.opacity(0.6).frame(height: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .overlay { if !isMissing { shape.strokeBorder(Color.dsTint, lineWidth: 1.5) } }
        .task(id: Request(spot: spot, locks: locks)) {
            if image == nil, spot.page == 1, let page = PagePictures.shared.closest(source.hash, .page) { image = page.strip(spot.rect) }
            let sharp = await SourceCropView.crop(bookmark: source.bookmark, fileName: source.fileName, page: spot.page, rect: spot.rect)
            if let sharp { image = sharp }
            isMissing = image == nil
        }
        // What it shows can be a number, so it goes when Dossier locks.
        .onReceive(NotificationCenter.default.publisher(for: PagePictures.didClose)) { _ in
            image = nil
            locks += 1
        }
    }
}
