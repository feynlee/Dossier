import SwiftUI

extension EnvironmentValues {
    /// True in the Vault and on a document's page. Those are scroll views and not lists, so `VaultGroup` draws its own
    /// rounded group.
    @Entry var vaultGroupsInScroll = false
}

/// A group of rows with a header and a footer. In a list it's a `Section`; in the Vault (a
/// scroll view) it draws the same rounded group itself, with a divider between rows.
struct VaultGroup<Content: View, Header: View, Footer: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var header: Header
    @ViewBuilder var footer: Footer

    @Environment(\.vaultGroupsInScroll) private var inScroll

    var body: some View {
        if inScroll {
            VStack(alignment: .leading, spacing: 6) {
                header
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                VStack(alignment: .leading, spacing: 0) {
                    Group(subviews: content) { rows in
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { Divider().padding(.leading, 16) }
                            row
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                        }
                    }
                }
                .buttonStyle(.plain)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.dsSurface))
                .padding(.horizontal, 16)
                footer
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
        } else {
            Section {
                content
            } header: {
                header
            } footer: {
                footer
            }
        }
    }
}

extension VaultGroup where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension VaultGroup where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
    }
}

extension VaultGroup where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension VaultGroup where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
    }
}

/// A row that opens something, in a `VaultGroup`: a chevron at the end in a scroll view, where the list
/// doesn't draw one.
struct VaultChevron: View {
    @Environment(\.vaultGroupsInScroll) private var inScroll

    var body: some View {
        if inScroll {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }
}
