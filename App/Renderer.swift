import CoreImage
import CoreImage.CIFilterBuiltins
import CuratorCore
import UIKit

/// Crops photos and matches their edits, for the screen and for export.
enum Renderer {
    private static let context = CIContext()
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func style(_ image: CIImage, _ styling: Styling?) -> CIImage {
        guard let styling, !styling.isPlain else { return image }
        let size = 32
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(size)
        filter.cubeData = styling.cube(size: size).withUnsafeBufferPointer { Data(buffer: $0) }
        filter.colorSpace = space
        return filter.outputImage ?? image
    }

    static func crop(_ image: CIImage, to format: Format, framing f: Framing) -> CIImage {
        let size = image.extent.size
        let c = format.crop(width: size.width, height: size.height, focusX: f.x, focusY: f.y, zoom: f.zoom)
        // Core Image counts from the bottom.
        let box = CGRect(x: c.x, y: size.height - c.y - c.height, width: c.width, height: c.height).integral.intersection(image.extent)
        return image.cropped(to: box).transformed(by: CGAffineTransform(translationX: -box.minX, y: -box.minY))
    }

    static func preview(_ image: UIImage, _ styling: Styling?) -> UIImage {
        guard let styling, !styling.isPlain, let input = CIImage(image: image) else { return image }
        return context.createCGImage(style(input, styling), from: input.extent).map { UIImage(cgImage: $0) } ?? image
    }

    /// Writes one finished picture. Cropped ones are at most 1440 wide, which is plenty for social apps.
    static func export(_ id: String, number: Int, format: Format, framing: Framing, styling: Styling, in folder: URL) async -> URL? {
        guard let full = await Library.full(id) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            // Wide colors stay wide. Where and with what it was taken stays out of the file.
            let isWide = full.colorSpace?.isWideGamutRGB ?? false
            let target = isWide && styling.isPlain ? CGColorSpace(name: CGColorSpace.displayP3) ?? space : space
            var image = crop(style(full, styling), to: format, framing: framing)
            if format != .original {
                let scale = min(1, 1440 / image.extent.width)
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
            }
            // Whole pixels only, so there's never a thin line along an edge.
            let box = CGRect(x: 0, y: 0, width: floor(image.extent.width), height: floor(image.extent.height))
            let file = folder.appendingPathComponent(String(format: "Curator %02d.jpg", number))
            let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
            do {
                try context.writeJPEGRepresentation(of: image.cropped(to: box).settingProperties([:]), to: file, colorSpace: target, options: [quality: 0.93])
                return file
            } catch {
                return nil
            }
        }.value
    }
}
