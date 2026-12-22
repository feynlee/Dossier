import SwiftUI

/// A small drawing of the Vault, for when it's still empty: a card, and folders with papers in them. They come up into
/// place one after the other.
struct StackDrawing: View {
    private static let categories = ["Identity", "Immigration", "Home"]
    /// It's drawn as large as the real one on a narrow screen, and then made smaller.
    private static let metrics = VaultMetrics(screen: CGSize(width: 340, height: 600), top: 0)
    private static let size = CGSize(width: 340, height: 270)
    private static let scale: CGFloat = 0.56

    @State private var isUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let metrics = Self.metrics
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(WalletColors.card(.passport).shadow(.drop(color: .black.opacity(0.2), radius: 7, y: 3)))
                .overlay(alignment: .topLeading) { name(symbol: "person.text.rectangle", width: 92).padding(18) }
                .frame(width: metrics.cardWidth, height: metrics.cardHeight)
                .offset(x: metrics.cardX)
                .modifier(rise(0))
            ForEach(Array(Self.categories.enumerated()), id: \.offset) { index, category in
                folder(category, papers: 3 - index, height: Self.size.height - y(of: index))
                    .offset(x: metrics.folderX, y: y(of: index))
                    .modifier(rise(index + 1))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .scaleEffect(Self.scale, anchor: .topLeading)
        .frame(width: Self.size.width * Self.scale, height: Self.size.height * Self.scale, alignment: .topLeading)
        .onAppear { isUp = true }
        .accessibilityHidden(true)
    }

    private func y(of index: Int) -> CGFloat { Self.metrics.peek + 14 + CGFloat(index) * Self.metrics.pitch }

    private func folder(_ category: String, papers: Int, height: CGFloat) -> some View {
        let style = CategoryStyle.of(category)
        return ZStack(alignment: .topLeading) {
            PaperEdges(count: papers, metrics: Self.metrics)
            FolderShape(height: height).fill(style.flap.shadow(.drop(color: .black.opacity(0.22), radius: 2.5, y: -1)))
            FolderEdge().stroke(.white.opacity(0.34), lineWidth: 1)
            name(symbol: style.symbol, width: 60 + 18 * CGFloat(papers)).padding(.leading, 16).padding(.top, 22)
        }
        .frame(width: Self.metrics.folderWidth, height: height, alignment: .topLeading)
    }

    /// A symbol and a line in the place of a name.
    private func name(symbol: String, width: CGFloat) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(width: 24)
            Capsule().fill(.white.opacity(0.7)).frame(width: width, height: 9)
        }
        .foregroundStyle(.white)
    }

    private func rise(_ order: Int) -> some ViewModifier {
        Rise(order: order, isUp: isUp || reduceMotion)
    }

    private struct Rise: ViewModifier {
        let order: Int
        let isUp: Bool

        func body(content: Content) -> some View {
            content
                .offset(y: isUp ? 0 : 60 + 20 * CGFloat(order))
                .opacity(isUp ? 1 : 0)
                .animation(.spring(duration: 0.65, bounce: 0.24).delay(0.12 + 0.07 * Double(order)), value: isUp)
        }
    }
}

#Preview {
    StackDrawing()
}
