import AppKit
import ImageIO
import AVFoundation
import CoreGraphics

/// Animated GIF written by ImageIO. ffmpeg builds a better palette, but this
/// path needs nothing installed, so the GIF petal is always available.
enum GIFJobs {

    /// A GIF above this many frames is slow to build and huge to send.
    private static let frameCap = 300

    // MARK: - From a video

    static func fromVideo(_ url: URL, fps: Int, width: Int,
                          to output: URL,
                          report: @escaping Converter.Reporter) async -> URL? {
        let asset = AVURLAsset(url: url)
        guard let seconds = try? await asset.load(.duration).seconds,
              seconds.isFinite, seconds > 0 else { return nil }

        let step = 1.0 / Double(max(fps, 1))
        var wanted = Int((seconds / step).rounded(.down))
        wanted = max(1, min(wanted, frameCap))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: step / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
        generator.maximumSize = CGSize(width: width, height: 0)

        var frames: [CGImage] = []
        for index in 0..<wanted {
            let time = CMTime(seconds: Double(index) * step, preferredTimescale: 600)
            guard let frame = try? await generator.image(at: time).image else { continue }
            frames.append(frame)
            if index % 10 == 0 {
                report(L("GIF %d/%d", index + 1, wanted))
            }
        }
        guard !frames.isEmpty else { return nil }
        return write(frames, fps: fps, width: width, to: output)
    }

    // MARK: - From a frame sequence

    static func fromSequence(_ sequence: FrameSequence, fps: Int, width: Int,
                             to output: URL,
                             report: @escaping Converter.Reporter) -> URL? {
        // A long shot would make an unusable GIF, so take every nth frame
        // rather than refusing or truncating the shot.
        let stride = max(1, sequence.urls.count / frameCap)
        var frames: [CGImage] = []
        for (index, url) in sequence.urls.enumerated() where index % stride == 0 {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            frames.append(image)
            if frames.count % 10 == 0 { report(L("GIF %d images", frames.count)) }
        }
        guard !frames.isEmpty else { return nil }
        return write(frames, fps: fps, width: width, to: output)
    }

    // MARK: - From stills

    static func fromImages(_ urls: [URL], fps: Int, width: Int, to output: URL) -> URL? {
        var frames: [CGImage] = []
        for url in urls.prefix(frameCap) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            frames.append(image)
        }
        guard !frames.isEmpty else { return nil }
        return write(frames, fps: fps, width: width, to: output)
    }

    // MARK: - The writer

    static func write(_ frames: [CGImage], fps: Int, width: Int, to output: URL) -> URL? {
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, "com.compuserve.gif" as CFString, frames.count, nil) else { return nil }

        // Loop forever. The file-level dictionary is the only place the loop
        // count can go; per-frame it is ignored.
        let file: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(destination, file as CFDictionary)

        // GIF delays are hundredths of a second, so they get rounded whatever we
        // ask for. Writing both the clamped and unclamped keys is what makes
        // browsers and Finder agree on the speed.
        let delay = max(0.02, (100.0 / Double(max(fps, 1))).rounded() / 100.0)
        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
        ]

        for frame in frames {
            let scaled = resize(frame, width: width) ?? frame
            CGImageDestinationAddImage(destination, scaled, frameProperties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        return output
    }

    /// Scales down only. An upscaled GIF is bigger for nothing.
    private static func resize(_ image: CGImage, width: Int) -> CGImage? {
        guard width > 0, image.width > width else { return nil }
        let height = max(1, Int((Double(image.height) * Double(width)
                                 / Double(image.width)).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
