import AVFoundation
import ImageIO
import AppKit

/// Turns an image sequence into something watchable or reviewable.
/// EXR is read by ImageIO natively; DPX is not, so DPX work goes through ffmpeg.
enum SequenceJobs {

    typealias Reporter = (String) -> Void

    // MARK: - Sequence to movie

    /// Returns the written file and whether 16-bit pixels were used end to end.
    static func encode(_ sequence: FrameSequence,
                       codec: AVVideoCodecType,
                       fps: Int,
                       maxWidth: Int?,
                       label: String,
                       report: @escaping Reporter) async -> (url: URL?, deep: Bool) {
        let formats: [OSType] = wantsDeepPixels(codec)
            ? [kCVPixelFormatType_64RGBALE, kCVPixelFormatType_32BGRA]
            : [kCVPixelFormatType_32BGRA]

        for format in formats {
            if let url = await attempt(sequence, codec: codec, fps: fps, maxWidth: maxWidth,
                                       pixelFormat: format, label: label, report: report) {
                return (url, format == kCVPixelFormatType_64RGBALE)
            }
        }
        return (nil, false)
    }

    private static func attempt(_ sequence: FrameSequence,
                                codec: AVVideoCodecType,
                                fps: Int,
                                maxWidth: Int?,
                                pixelFormat: OSType,
                                label: String,
                                report: @escaping Reporter) async -> URL? {
        guard let probe = image(at: sequence.urls[0]) else { return nil }
        let (width, height) = targetSize(probe, maxWidth: maxWidth)

        let isCompressed = (codec == .h264 || codec == .hevc)
        let fileType: AVFileType = isCompressed ? .mp4 : .mov
        let output = Converter.output(in: sequence.directory,
                                      base: sequence.baseName,
                                      ext: isCompressed ? "mp4" : "mov")

        guard let writer = try? AVAssetWriter(outputURL: output, fileType: fileType) else {
            return nil
        }

        var settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        if isCompressed {
            // A review file is a Rec.709 deliverable, so tag it as one.
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        }

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(pixelFormat),
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ])

        guard writer.canAdd(input) else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        writer.add(input)
        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        writer.startSession(atSourceTime: .zero)

        var failed = false
        for (index, url) in sequence.urls.enumerated() {
            while !input.isReadyForMoreMediaData {
                try? await Task.sleep(nanoseconds: 4_000_000)
            }
            if index % 10 == 0 {
                let percent = Int((Double(index) / Double(sequence.count) * 100).rounded())
                report(L("%@ %d %%", label, percent))
            }
            guard let frame = image(at: url),
                  let pool = adaptor.pixelBufferPool,
                  let buffer = makeBuffer(pool: pool),
                  fill(buffer, with: frame) else { failed = true; break }

            let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))
            guard adaptor.append(buffer, withPresentationTime: time) else {
                failed = true
                break
            }
        }

        input.markAsFinished()
        if failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        if writer.status == .completed { return output }
        try? FileManager.default.removeItem(at: output)
        return nil
    }

    // MARK: - Sequence to stills

    static func stills(_ sequence: FrameSequence,
                       type: ImageType,
                       deep: Bool,
                       label: String,
                       report: @escaping Reporter) -> Converter.Outcome {
        var outcome = Converter.Outcome()
        var last: URL?

        for (index, url) in sequence.urls.enumerated() {
            if index % 10 == 0 {
                let percent = Int((Double(index) / Double(sequence.count) * 100).rounded())
                report(L("%@ %d %%", label, percent))
            }
            guard var frame = image(at: url) else { outcome.failed += 1; continue }
            // EXR frames arrive as 32-bit float, so both depths need a redraw:
            // promoting to 16 bits, and just as much flattening to 8.
            if let normalized = redraw(frame, bits: deep ? 16 : 8) { frame = normalized }

            let output = Converter.output(for: url, ext: type.ext)
            guard let destination = CGImageDestinationCreateWithURL(
                output as CFURL, type.identifier as CFString, 1, nil) else {
                outcome.failed += 1
                continue
            }
            CGImageDestinationAddImage(destination, frame, nil)
            if CGImageDestinationFinalize(destination) {
                outcome.done += 1
                last = output
            } else {
                outcome.failed += 1
                try? FileManager.default.removeItem(at: output)
            }
        }

        outcome.message = Converter.summary(outcome, verb: label, lastOutput: last,
                                            total: sequence.count)
        return outcome
    }

    /// One frame encoded in memory, so the wheel can multiply by the frame count.
    static func encodedFrameSize(_ sequence: FrameSequence,
                                 type: ImageType,
                                 deep: Bool) -> Int? {
        guard let first = sequence.urls.first,
              let frame = image(at: first),
              let normalized = redraw(frame, bits: deep ? 16 : 8) else { return nil }
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, normalized, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer.length
    }

    // MARK: - Contact sheet

    static func contactSheet(_ sequence: FrameSequence, columns: Int = 6) -> URL? {
        let wanted = min(columns * 4, sequence.count)
        guard wanted > 0 else { return nil }

        // Evenly spaced picks across the shot.
        var picks: [(Int, URL)] = []
        for slot in 0..<wanted {
            let index = wanted == 1 ? 0 : Int((Double(slot) / Double(wanted - 1)
                                               * Double(sequence.count - 1)).rounded())
            picks.append((sequence.frames[index], sequence.urls[index]))
        }

        guard let probe = image(at: picks[0].1) else { return nil }
        let cellWidth = 320
        let cellHeight = max(1, Int((Double(cellWidth) * Double(probe.height)
                                     / Double(probe.width)).rounded()))
        let caption = 22
        let rows = Int(ceil(Double(wanted) / Double(columns)))
        let sheetWidth = cellWidth * columns
        let sheetHeight = (cellHeight + caption) * rows

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: sheetWidth, height: sheetHeight,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        ctx.setFillColor(CGColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight))

        let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics

        for (slot, pick) in picks.enumerated() {
            let column = slot % columns
            let row = slot / columns
            let x = column * cellWidth
            // Rows run top to bottom, the context bottom to top.
            let y = sheetHeight - (row + 1) * (cellHeight + caption)

            if let frame = image(at: pick.1) {
                ctx.interpolationQuality = .high
                ctx.draw(frame, in: CGRect(x: x + 2, y: y + caption + 2,
                                           width: cellWidth - 4, height: cellHeight - 4))
            }
            let text = NSAttributedString(string: String(pick.0), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.75)
            ])
            text.draw(at: NSPoint(x: x + 6, y: y + 5))
        }

        NSGraphicsContext.restoreGraphicsState()

        guard let sheet = ctx.makeImage() else { return nil }
        let output = Converter.output(in: sequence.directory,
                                      base: L("%@ contact sheet", sequence.baseName),
                                      ext: "jpg")
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, sheet, [
            kCGImageDestinationLossyCompressionQuality: 0.9
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output : nil
    }

    // MARK: - Gap report

    static func gapReport(_ sequence: FrameSequence) -> String {
        let span = "\(sequence.firstFrame)→\(sequence.lastFrame)"
        let missing = sequence.missing
        guard !missing.isEmpty else {
            return L("%d images, %@, no gap", sequence.count, span)
        }
        let shown = missing.prefix(6).map(String.init).joined(separator: ", ")
        let more = missing.count > 6 ? "…" : ""
        return L("%d gap(s): %@%@", missing.count, shown, more)
    }

    // MARK: - Pixels

    private static func wantsDeepPixels(_ codec: AVVideoCodecType) -> Bool {
        codec == .proRes4444
    }

    private static func image(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func targetSize(_ image: CGImage, maxWidth: Int?) -> (Int, Int) {
        var width = image.width
        var height = image.height
        if let maxWidth, width > maxWidth {
            height = max(1, Int((Double(maxWidth) * Double(height) / Double(width)).rounded()))
            width = maxWidth
        }
        // Video encoders want even dimensions.
        if width % 2 == 1 { width -= 1 }
        if height % 2 == 1 { height -= 1 }
        return (max(2, width), max(2, height))
    }

    private static func makeBuffer(pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess else {
            return nil
        }
        return buffer
    }

    /// Draws a frame into a pixel buffer, going through sRGB so linear EXR data
    /// lands display-referred rather than crushed.
    private static func fill(_ buffer: CVPixelBuffer, with image: CGImage) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return false }

        let bitsPerComponent: Int
        let bitmapInfo: UInt32
        if format == kCVPixelFormatType_64RGBALE {
            bitsPerComponent = 16
            bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.byteOrder16Little.rawValue
        } else {
            bitsPerComponent = 8
            bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        }

        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                  width: width, height: height,
                                  bitsPerComponent: bitsPerComponent,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: space,
                                  bitmapInfo: bitmapInfo) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }

    /// Re-renders a frame at an exact bit depth, through sRGB.
    private static func redraw(_ image: CGImage, bits: Int) -> CGImage? {
        var info = CGImageAlphaInfo.premultipliedLast.rawValue
        if bits == 16 { info |= CGBitmapInfo.byteOrder16Little.rawValue }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: bits, bytesPerRow: 0, space: space,
                                  bitmapInfo: info)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }
}
