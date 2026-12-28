import AppKit
import AVFoundation
import ImageIO

/// Works out what a petal would produce, before the mouse is released.
///
/// Honesty rules, shown in the label itself:
///   plain  — the exact byte count (ImageIO in memory matches its own file output)
///   ≈      — a model or a framework estimate
///   ≤      — a ceiling the setting enforces
/// Anything that cannot be known without doing the work shows nothing at all.
/// Every method is called from the main thread; background work hops back
/// through `DispatchQueue.main` before touching any state.
final class SizeEstimator: @unchecked Sendable {

    enum Confidence {
        case exact, approximate, atMost

        var mark: String {
            switch self {
            case .exact:       return "exact"
            case .approximate: return "≈"
            case .atMost:      return "≤"
            }
        }
    }

    /// Bumped whenever the wheel changes what it shows, so late results are dropped.
    private var generation = 0
    private var cache: [String: String] = [:]

    func cancel() {
        generation += 1
    }

    /// Starts one background job per petal. `update` runs on the main thread as
    /// each result lands, so the wheel fills in progressively.
    func estimate(_ petals: [Petal],
                  urls: [URL],
                  update: @escaping (Int, String) -> Void) {
        generation += 1
        let generation = self.generation

        for (index, petal) in petals.enumerated() where petal.enabled {
            let key = Self.key(petal.action, urls: urls)
            if let cached = cache[key] {
                update(index, cached)
                continue
            }
            Task.detached(priority: .utility) { [weak self] in
                guard let result = await Self.estimate(petal.action, urls: urls) else { return }
                let text = Self.format(result.bytes, result.confidence)
                DispatchQueue.main.async {
                    guard let self, generation == self.generation else { return }
                    self.cache[key] = text
                    update(index, text)
                }
            }
        }
    }

    // MARK: - Cache key

    private static func key(_ action: PetalAction, urls: [URL]) -> String {
        let first = urls.first
        let size = first.map { fileSize($0) } ?? 0
        return "\(String(describing: action))|\(urls.count)|\(first?.path ?? "")|\(size)"
    }

    // MARK: - The work

    /// The raw figure behind a label. Exposed so `--selftest` can measure it
    /// against the file that actually gets written.
    static func estimate(_ action: PetalAction,
                         urls: [URL]) async -> (bytes: Int, confidence: Confidence)? {
        guard let first = urls.first else { return nil }
        let count = urls.count

        switch action {

        case let .image(type, quality, maxWidth, strip):
            guard Converter.canWrite(type) else { return nil }
            guard affordable(type, outputPixelsOf: first, maxWidth: maxWidth) else { return nil }
            guard let bytes = ImageJobs.encodedSize(first, type: type, quality: quality,
                                                    maxWidth: maxWidth,
                                                    strip: strip) else { return nil }
            // One file is encoded for real, so the figure IS the file. Several
            // files are the first one times the count, which is a guess.
            return (bytes * count, count == 1 ? .exact : .approximate)

        case let .avPreset(name, container):
            // AVFoundation reports the preset's bitrate budget, not a prediction:
            // on simple material the real file lands far under it. Measured at
            // 39x over on a synthetic clip, so this is a ceiling, never a guess.
            guard let bytes = await exportEstimate(first, preset: name,
                                                   container: container) else { return nil }
            return (Int(bytes) * count, .atMost)

        case let .avSizeLimited(megabytes):
            // This one is enforced by AVFoundation, so it really is a ceiling.
            return (megabytes * 1_000_000 * count, .atMost)

        case .avStripAudio:
            guard let bytes = await videoTrackBytes(first) else { return nil }
            return (bytes * count, .approximate)

        case .avAudioOnly:
            guard let bytes = await exportEstimate(first, preset: AVAssetExportPresetAppleM4A,
                                                   container: .m4a) else { return nil }
            return (Int(bytes) * count, .approximate)

        case let .audioNative(audioFormat, bitrate):
            return audioEstimate(first, format: audioFormat, bitrate: bitrate, count: count)

        case let .sequenceStills(type, deep):
            guard let sequence = FrameSequence.detect(from: urls),
                  sequence.isNativelyReadable,
                  let bytes = SequenceJobs.encodedFrameSize(sequence, type: type, deep: deep)
            else { return nil }
            return (bytes * sequence.count, .approximate)

        case let .pdfFromImages(paper):
            // The whole PDF is built in memory, so this is the file, not a
            // prediction -- but it costs one image encode per page, so it is
            // only offered while the selection stays within the time budget.
            guard count <= 8,
                  affordable(.jpeg, outputPixelsOf: first, maxWidth: nil),
                  let bytes = PDFJobs.imagesToPDFSize(urls, paper: paper) else { return nil }
            return (bytes, .exact)

        case .zip:
            guard let total = totalSize(urls) else { return nil }
            return (total, .atMost)

        default:
            // Movies from sequences, every ffmpeg path, and the plain actions:
            // no way to know without doing the work, so say nothing.
            return nil
        }
    }

    // MARK: - Per-medium estimates

    private static func exportEstimate(_ url: URL,
                                                   preset: String,
                                                   container: Container) async -> Int64? {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            return nil
        }
        let supported = session.supportedFileTypes
        session.outputFileType = supported.contains(container.fileType)
            ? container.fileType
            : supported.first
        // Not bridged to async in this SDK, so the callback is wrapped by hand.
        let bytes: Int64 = await withCheckedContinuation { continuation in
            session.estimateOutputFileLength { length, error in
                continuation.resume(returning: error == nil ? length : 0)
            }
        }
        return bytes > 0 ? bytes : nil
    }

    private static func videoTrackBytes(_ url: URL) async -> Int? {
        let asset = AVURLAsset(url: url)
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                return nil
            }
            let bytes = try await track.load(.totalSampleDataLength)
            return bytes > 0 ? Int(bytes) : nil
        } catch {
            return nil
        }
    }

    private static func audioEstimate(_ url: URL,
                                      format audioFormat: AudioOut,
                                      bitrate: Int,
                                      count: Int) -> (bytes: Int, confidence: Confidence)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let rate = file.fileFormat.sampleRate
        guard rate > 0 else { return nil }
        let seconds = Double(file.length) / rate
        let channels = Int(file.fileFormat.channelCount)

        switch audioFormat {
        case .wav, .aiff:
            // 24-bit PCM: the arithmetic is the file, bar a small header.
            let bytes = Int(seconds * rate) * channels * 3 + 1_024
            return (bytes * count, .approximate)
        case .m4a:
            // Measured: the AAC encoder lands a little above the rate asked for
            // (281 kbps for 256k) and the MP4 boxes add their own bytes, so this
            // is good to roughly 15 % — an approximation, not a ceiling.
            // The petal's rate is only a request: AAC refuses a high rate on a
            // low sample rate, so the real one can be lower. Estimate from what
            // the encoder will actually take, or the petal would promise a size
            // four times the file it produces.
            let asked = AVJobs.aacBitrate(bitrate, sampleRate: rate,
                                          channels: file.fileFormat.channelCount)
            return (Int(seconds * Double(asked) / 8) * count, .approximate)
        }
    }

    // MARK: - Helpers

    // MARK: - Affordability

    /// Measured on this machine, milliseconds per megapixel to encode:
    /// TIFF 0.4, PNG 3.9, JPEG 5.4, HEIC 6.3, AVIF 86.6. AVIF costs twenty times
    /// the others, so it is the only one that realistically runs out of budget.
    private static func millisecondsPerMegapixel(_ type: ImageType) -> Double {
        switch type {
        case .tiff: return 1
        case .png:  return 5
        case .jpeg: return 7
        case .heic: return 8
        case .avif: return 95
        // Not measured: no PSD was to hand. RLE-packed channels, so it should
        // sit near TIFF, and the figure only decides whether an estimate is
        // worth computing while the drag is held.
        case .psd:  return 3
        }
    }

    /// Time the estimator will spend on one petal while a drag is held. Past it
    /// no figure is shown at all: extrapolating from a small proxy was tried and
    /// measured 88 % off, which is worse than saying nothing.
    private static let budgetMilliseconds = 1_000.0

    private static func affordable(_ type: ImageType,
                                   outputPixelsOf url: URL,
                                   maxWidth: Int?) -> Bool {
        guard var (width, height) = pixelDimensions(url) else { return false }
        if let maxWidth, width > maxWidth {
            height = max(1, height * maxWidth / width)
            width = maxWidth
        }
        let megapixels = Double(width) * Double(height) / 1_000_000
        return megapixels * millisecondsPerMegapixel(type) <= budgetMilliseconds
    }

    static func format(_ bytes: Int, _ confidence: Confidence) -> String {
        let text = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        switch confidence {
        case .exact:       return text
        case .approximate: return "≈ \(text)"
        case .atMost:      return "≤ \(text)"
        }
    }

    private static func fileSize(_ url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? Int) ?? 0
    }

    private static func pixelDimensions(_ url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    private static func pixelCount(_ url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return width * height
    }

    /// nil as soon as there is a folder: its own size is a few bytes of
    /// directory entry, and adding up a tree is no work for an open wheel.
    private static func totalSize(_ urls: [URL]) -> Int? {
        var total = 0
        for url in urls {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            if attributes?[.type] as? FileAttributeType == .typeDirectory { return nil }
            total += (attributes?[.size] as? Int) ?? 0
        }
        return total > 0 ? total : nil
    }

    /// The source size, for the hub, so the figures on the petals mean something.
    static func sourceSize(_ urls: [URL]) -> String? {
        guard let total = totalSize(urls) else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
    }
}
