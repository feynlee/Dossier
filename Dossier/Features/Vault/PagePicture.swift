import SwiftUI
import UIKit

/// A document's first page, filling the frame you give it. Until its picture is there, it shows the same page in
/// another size if one is in memory, else the placeholder.
///
/// When Dossier locks, the picture goes. It comes back once Dossier is open.
struct PagePicture<Placeholder: View>: View {
    private let source: PagePictures.Source
    private let size: PagePictures.Size
    private let placeholder: Placeholder

    @State private var loaded: Loaded?
    /// Counts the times Dossier locked while this was on screen.
    @State private var locks = 0

    private struct Request: Equatable {
        var source: PagePictures.Source
        var size: PagePictures.Size
        var locks: Int
    }

    private struct Loaded {
        var request: Request
        var image: UIImage
    }

    init(source: PagePictures.Source, size: PagePictures.Size, @ViewBuilder placeholder: () -> Placeholder) {
        self.source = source
        self.size = size
        self.placeholder = placeholder()
    }

    var body: some View {
        let request = Request(source: source, size: size, locks: locks)
        // A page that is taller than the frame shows its top. As an overlay, it can't make the frame larger.
        Color.clear
            .overlay(alignment: .top) {
                if let image = shown(for: request) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    placeholder
                }
            }
            .clipped()
        .task(id: request) {
            guard loaded?.request != request else { return }
            // A picture that takes the place of the same page in another size doesn't fade in.
            let showsPage = shown(for: request) != nil
            guard let image = await PagePictures.shared.picture(of: source, size) else { return }
            withAnimation(showsPage ? nil : .easeOut(duration: 0.15)) { loaded = Loaded(request: request, image: image) }
        }
        .onReceive(NotificationCenter.default.publisher(for: PagePictures.didClose)) { _ in
            loaded = nil
            locks += 1
        }
    }

    private func shown(for request: Request) -> UIImage? {
        if let loaded, loaded.request == request { return loaded.image }
        return PagePictures.shared.closest(source.hash, size)
    }
}
