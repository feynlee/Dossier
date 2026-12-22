import SwiftUI

/// A document's first page in a small rounded frame, or its kind's symbol when there's no file.
struct WalletThumbnail: View {
    let card: VaultCard
    var width: CGFloat = 58
    var height: CGFloat = 72

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        PagePicture(source: PagePictures.Source(hash: card.hash, bookmark: card.bookmark, fileName: card.fileName), size: .card) {
            shape.fill(.white.opacity(0.18))
            Image(systemName: card.kind.symbol)
                .font(.system(size: width * 0.4, weight: .medium))
                .foregroundStyle(.white)
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
        .accessibilityHidden(true)
    }
}
