import SwiftUI

/// A document's first page as a sheet of paper: in a folder, on its own page, and small on a card.
///
/// A page that shows a number stays covered until numbers can show: while the check that unlocked Dossier can't open
/// them, and with "Face ID for each screen" on, until you open the document.
struct PaperPicture: View {
    let source: PagePictures.Source
    let size: PagePictures.Size
    /// The document's symbol, for a page without a picture.
    let symbol: String
    let showsNumber: Bool
    /// Face ID passed for this document.
    var isUnlocked = false
    var cornerRadius: CGFloat = 7

    @AppStorage(ScreenCheck.settingKey) private var asksFirst = false

    private var isCovered: Bool {
        showsNumber && !isUnlocked && (asksFirst || VaultSession.shared.context == nil)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // The shadow is the shape's own, so the picture doesn't have to be drawn again to make it. The picture fills
        // the paper: as an overlay, it can't make the paper larger.
        shape.fill(.white.shadow(.drop(color: .black.opacity(0.18), radius: 3, y: 1)))
            .overlay {
                Group {
                    if isCovered {
                        BlankPaper(symbol: "lock.fill")
                    } else if source.bookmark == nil {
                        BlankPaper(symbol: symbol)
                    } else {
                        PagePicture(source: source, size: size) { BlankPaper(symbol: symbol) }
                    }
                }
                .clipShape(shape)
            }
            .overlay { shape.strokeBorder(.black.opacity(0.14), lineWidth: 0.6) }
            .animation(.easeOut(duration: 0.2), value: isCovered)
            .accessibilityHidden(true)
    }
}

/// A paper without a picture: the lines of a letter, and a symbol.
private struct BlankPaper: View {
    let symbol: String

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, line = max(width / 60, 1)
            VStack(alignment: .leading, spacing: width * 0.045) {
                Image(systemName: symbol)
                    .font(.system(size: width * 0.13, weight: .medium))
                    .foregroundStyle(Color(light: 0xA9AAC4, dark: 0xA9AAC4))
                    .padding(.bottom, width * 0.04)
                ForEach(Array([0.62, 0.8, 0.74, 0.8, 0.46].enumerated()), id: \.offset) { _, part in
                    Capsule().fill(.black.opacity(0.09)).frame(width: width * part, height: line * 1.6)
                }
            }
            .padding(width * 0.1)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .background(.white)
            .clipped()
        }
    }
}
