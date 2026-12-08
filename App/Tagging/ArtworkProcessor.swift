import Foundation
import UIKit

/// Ports Musicolet's `Tag2Activity.K0` + `k8.f.c` album artwork normalization pipeline:
/// 1. Normalizes EXIF orientation.
/// 2. Scales down proportionally so max(width, height) <= 800 px.
/// 3. Compresses to JPEG quality 90%.
enum ArtworkProcessor {
    static let maxDimensionPx: CGFloat = 800.0
    static let jpegQuality: CGFloat = 0.90

    /// Processes raw image data (JPEG/PNG/HEIC/WebP) into Musicolet-compliant JPEG artwork bytes.
    static func process(imageData: Data) -> Data? {
        guard let image = UIImage(data: imageData) else { return nil }
        return process(image: image)
    }

    /// Normalizes orientation, downscales to at most 800x800 px, and compresses to JPEG 90%.
    static func process(image: UIImage) -> Data? {
        let sourceWidth = image.size.width * image.scale
        let sourceHeight = image.size.height * image.scale
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }

        let targetSize: CGSize
        if sourceWidth > maxDimensionPx || sourceHeight > maxDimensionPx {
            if sourceWidth >= sourceHeight {
                let ratio = maxDimensionPx / sourceWidth
                targetSize = CGSize(width: maxDimensionPx, height: max(1, (sourceHeight * ratio).rounded()))
            } else {
                let ratio = maxDimensionPx / sourceHeight
                targetSize = CGSize(width: max(1, (sourceWidth * ratio).rounded()), height: maxDimensionPx)
            }
        } else {
            targetSize = CGSize(width: sourceWidth.rounded(), height: sourceHeight.rounded())
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        // Drawing through UIImage.draw(in:) automatically applies EXIF orientation.
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        return rendered.jpegData(compressionQuality: jpegQuality)
    }
}
