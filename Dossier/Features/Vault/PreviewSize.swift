import SwiftUI
import UIKit

/// The sizes the document preview settles on. The fields always keep at least a quarter of the screen.
enum PreviewSize: String, CaseIterable {
    case collapsed, medium, large

    static let barHeight: CGFloat = 60
    static let maxFraction: CGFloat = 0.75
    /// The sizes the handle moves between: dragged all the way up, the file folds into one line.
    static let resizable: [PreviewSize] = [.collapsed, .medium, .large]

    func height(in total: CGFloat) -> CGFloat {
        switch self {
        case .collapsed: Self.barHeight
        case .medium: total * 0.42
        case .large: total * 0.72
        }
    }
}

/// The grabber between the file and its fields, while the file is shown. Drag it, or double-tap it, to make
/// the file half or large.
struct PreviewHandle: View {
    @Binding var size: PreviewSize

    var body: some View {
        Capsule()
            .fill(Color(uiColor: .tertiaryLabel))
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .frame(height: 20)
            .background(Color(uiColor: .systemGroupedBackground))
            .overlay(alignment: .top) { Divider() }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                withAnimation(.snappy) { size = size == .large ? .medium : .large }
            }
            .accessibilityElement()
            .accessibilityLabel("Document preview size")
            .accessibilityValue(size == .large ? "Large" : size == .medium ? "Half" : "Hidden")
            .accessibilityHint("Swipe up or down to change it.")
            .accessibilityAdjustableAction { direction in
                let all = PreviewSize.resizable, index = all.firstIndex(of: size) ?? 0
                withAnimation(.snappy) {
                    switch direction {
                    case .increment: size = all[min(index + 1, all.count - 1)]
                    case .decrement: size = all[max(index - 1, 0)]
                    @unknown default: break
                    }
                }
            }
    }
}

/// The file folded into one line. Tap it to show the file again.
struct CollapsedPreviewBar: View {
    let document: SourceDocument
    let isLocked: Bool
    let onExpand: () -> Void

    var body: some View {
        Button(action: onExpand) {
            HStack(spacing: 12) {
                Image(systemName: isLocked ? "lock.doc" : "doc.text")
                    .font(.title3)
                    .foregroundStyle(Color.dsTint)
                    .frame(width: 32, height: 36)
                    .background(Color.dsTintSoft, in: RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(document.fileName).font(.subheadline).lineLimit(1).foregroundStyle(.primary)
                    Text(isLocked ? "Locked" : (document.pageCount == 1 ? "1 page" : "\(document.pageCount) pages"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Label("Show", systemImage: "eye")
                    .labelStyle(.iconOnly)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.dsTint)
            }
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .accessibilityLabel("Show \(document.fileName)")
    }
}
