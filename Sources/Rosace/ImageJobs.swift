import Foundation
import ImageIO
import CoreGraphics

/// Still images, through ImageIO. macOS writes JPEG, PNG, TIFF, HEIC, AVIF and
/// EXR natively, so this needs no external binary and folds HDR down to SDR.
enum ImageJobs {

    /// Everything needed to write one output, shared by the writer and the size
    /// estimator so an estimate cannot drift from the real file.
    struct Prepared {
        let image: CGImage
        let properties: CFDictionary
    }

    static func prepared(_ url: URL,
                         type: ImageType,
                         quality: Double,
                         maxWidth: Int?,
                         strip: Bool) -> Prepared? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              var image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        if let maxWidth, image.width > maxWidth {
            if let scaled = scale(image, toWidth: maxWidth) { image = scaled }
        }

        var properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        if let sourceProps = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as? [CFString: Any] {
            if strip {
                // Keep only what is needed to display the pixels correctly.
                if let orientation = sourceProps[kCGImagePropertyOrientation] {
                    properties[kCGImagePropertyOrientation] = orientation
                }
            } else {
                for (key, value) in sourceProps
                where key != kCGImagePropertyPixelWidth && key != kCGImagePropertyPixelHeight {
                    properties[key] = value
                }
            }
        }

        return Prepared(image: image, properties: properties as CFDictionary)
    }

    // MARK: - Writing

    static func run(_ urls: [URL],
                    type: ImageType,
                    quality: Double,
                    maxWidth: Int?,
                    strip: Bool) -> Converter.Outcome {
        var outcome = Converter.Outcome()
        var lastOutput: URL?

        for url in urls {
            guard let plan = prepared(url, type: type, quality: quality,
                                      maxWidth: maxWidth, strip: strip) else {
                outcome.failed += 1
                continue
            }

            let output = Converter.output(for: url, ext: type.ext)
            guard let destination = CGImageDestinationCreateWithURL(
                output as CFURL, type.identifier as CFString, 1, nil) else {
                outcome.failed += 1
                continue
            }
            CGImageDestinationAddImage(destination, plan.image, plan.properties)
            if CGImageDestinationFinalize(destination) {
                outcome.done += 1
                lastOutput = output
            } else {
                outcome.failed += 1
                try? FileManager.default.removeItem(at: output)
            }
        }

        outcome.message = Converter.summary(outcome,
                                            verb: type.ext.uppercased(),
                                            lastOutput: lastOutput,
                                            total: urls.count)
        if outcome.done == 0, outcome.failed > 0, !Converter.canWrite(type) {
            outcome.message = L("%@ is not supported for writing here", type.ext.uppercased())
        }
        return outcome
    }

    /// Encodes into memory and returns the byte count. ImageIO produces exactly
    /// the same bytes here as it would write to disk, so this is not an estimate.
    static func encodedSize(_ url: URL,
                            type: ImageType,
                            quality: Double,
                            maxWidth: Int?,
                            strip: Bool) -> Int? {
        guard let plan = prepared(url, type: type, quality: quality,
                                  maxWidth: maxWidth, strip: strip) else { return nil }
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, plan.image, plan.properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer.length
    }

    /// Scales in pixel space, so the stored orientation stays valid.
    private static func scale(_ image: CGImage, toWidth width: Int) -> CGImage? {
        let height = max(1, Int((Double(width) * Double(image.height)
                                 / Double(image.width)).rounded()))
        let sourceSpace = image.colorSpace
        let space = (sourceSpace?.model == .rgb ? sourceSpace : nil)
            ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil,
                                  width: width,
                                  height: height,
                                  bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}
