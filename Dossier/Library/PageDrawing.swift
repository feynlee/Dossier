import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UIKit

/// Draws the first page of a file at the size of a picture. A 12-megapixel photo is made small while it's decoded,
/// and a PDF is drawn small.
nonisolated enum PageDrawing {
    /// The first page of a document's file. Nil when the file is gone or can't be read.
    @concurrent
    static func picture(of source: PagePictures.Source, _ size: PagePictures.Size, waits: Bool) async -> UIImage? {
        guard let data = await contents(of: source.bookmark, waits: waits), !Task.isCancelled else { return nil }
        return picture(data, fileName: source.fileName, size)
    }

    static func picture(_ data: Data, fileName: String, _ size: PagePictures.Size) -> UIImage? {
        // What PDFKit and ImageIO leave behind goes at once, not when the thread is done.
        autoreleasepool {
            let isPDF = data.starts(with: Data("%PDF".utf8)) || fileName.lowercased().hasSuffix(".pdf")
            return (isPDF ? page(of: data, size) : photo(data, size)).map { UIImage(cgImage: $0) }
        }
    }

    // MARK: File

    /// A file that is still in iCloud is asked for, and waited for as long as someone wants the picture. Nothing
    /// blocks a thread meanwhile.
    private static func contents(of bookmark: Data?, waits: Bool) async -> Data? {
        guard let bookmark else { return nil }
        var pause = Duration.milliseconds(500)
        while !Task.isCancelled {
            // Found again each time: a URL remembers what it was told about its file.
            guard let url = FileAccess.resolve(bookmark)?.url else { return nil }
            guard FileAccess.info(for: url)?.isDownloaded == false else { return try? FileAccess.read(url) }
            guard waits else { return nil }
            FileAccess.requestDownload(url)
            try? await Task.sleep(for: pause)
            pause = min(pause * 2, .seconds(5))
        }
        return nil
    }

    // MARK: PDF

    private static func page(of data: Data, _ size: PagePictures.Size) -> CGImage? {
        guard let document = PDFDocument(data: data), !document.isLocked, let page = document.page(at: 0) else { return nil }
        let box = page.bounds(for: .cropBox)
        let isTurned = page.rotation % 180 != 0
        let pixels = size.pixels(for: isTurned ? CGSize(width: box.height, height: box.width) : box.size)
        guard pixels != .zero else { return nil }
        // PDFKit knows how to draw a page that is turned or cropped. It may return more pixels than asked for.
        if page.rotation % 360 != 0 || box.origin != .zero || box != page.bounds(for: .mediaBox) {
            return page.thumbnail(of: pixels, for: .cropBox).cgImage.flatMap { image in
                paper(pixels) { $0.draw(image, in: CGRect(origin: .zero, size: pixels)) }
            }
        }
        return paper(pixels) { context in
            context.scaleBy(x: pixels.width / box.width, y: pixels.height / box.height)
            page.draw(with: .mediaBox, to: context)
        }
    }

    /// A white sheet with something drawn on it.
    private static func paper(_ pixels: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: pixels))
        draw(context)
        return context.makeImage()
    }

    // MARK: Photo

    private static func photo(_ data: Data, _ size: PagePictures.Size) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let page = photoSize(source) else { return nil }
        let pixels = size.pixels(for: page)
        let options: [CFString: Any] = [
            // The small picture that a camera puts in the file is too small.
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // Upright, whichever way the camera was held.
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pixels.width, pixels.height),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        // A copy has no clear parts: they would turn black.
        return isOpaque ? image : paper(CGSize(width: image.width, height: image.height)) {
            $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    /// A photo's size when it's upright, from its header.
    private static func photoSize(_ source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        // From 5 on, the camera was held sideways.
        let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}
