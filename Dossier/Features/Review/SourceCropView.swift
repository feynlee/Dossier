import CoreGraphics
import SwiftUI
import UIKit

/// The strip of the original page a value was read from, re-rendered from the file in your folder. Nothing
/// from the page is stored in the vault: only the line's position.
struct SourceCropView: View {
    let bookmark: Data?
    let fileName: String
    let page: Int
    let rect: CGRect

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.dsTint, lineWidth: 1.5))
                    .accessibilityLabel("The line on page \(page) this value was read from")
            } else if !failed {
                RoundedRectangle(cornerRadius: 8).fill(Color(uiColor: .systemGroupedBackground)).frame(height: 44)
                    .overlay(ProgressView())
            }
        }
        .task(id: "\(fileName)#\(page)#\(rect.debugDescription)") {
            image = await Self.crop(bookmark: bookmark, fileName: fileName, page: page, rect: rect)
            failed = image == nil
        }
    }

    @concurrent
    static func crop(bookmark: Data?, fileName: String, page: Int, rect: CGRect) async -> UIImage? {
        guard let bookmark, let url = FileAccess.resolve(bookmark)?.url,
              let data = try? FileAccess.read(url),
              let image = try? PageReader.renderPage(page - 1, of: data, fileName: fileName) else { return nil }
        return UIImage(cgImage: image).strip(rect)
    }
}

nonisolated extension UIImage {
    /// The part of a page around one line, which is given as a part of the page. It has a little of the line's
    /// surroundings, so you can see where on the page it is.
    func strip(_ rect: CGRect) -> UIImage? {
        guard let cgImage else { return nil }
        let width = CGFloat(cgImage.width), height = CGFloat(cgImage.height)
        let padded = CGRect(
            x: (rect.minX - 0.04) * width,
            y: (rect.minY - rect.height * 0.8) * height,
            width: (rect.width + 0.08) * width,
            height: rect.height * 2.6 * height
        ).intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !padded.isEmpty else { return nil }
        return cgImage.cropping(to: padded.integral).map { UIImage(cgImage: $0) }
    }
}
