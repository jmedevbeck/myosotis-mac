import AVFoundation
import ImageIO

/// Video and audio work done with the system frameworks.
/// AVAssetExportSession sits on VideoToolbox, so H.264/HEVC/ProRes are hardware
/// accelerated on Apple Silicon without bundling anything.
enum AVJobs {

    typealias Reporter = (String) -> Void

    // MARK: - Generic export

    static func export(asset: AVAsset,
                       presetName: String,
                       preferred: AVFileType,
                       input: URL,
                       label: String,
                       limitBytes: Int64?,
                       report: @escaping Reporter) async -> URL? {
        guard let session = AVAssetExportSession(asset: asset, presetName: presetName) else {
            return nil
        }
        let supported = session.supportedFileTypes
        let fileType = supported.contains(preferred) ? preferred : (supported.first ?? preferred)
        let output = Converter.output(for: input, ext: Container.ext(for: fileType))

        session.outputURL = output
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true
        if let limitBytes { session.fileLengthLimit = limitBytes }

        let ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if Task.isCancelled { break }
                let percent = Int((session.progress * 100).rounded())
                report("\(label) \(percent) %")
            }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        ticker.cancel()

        if session.status == .completed { return output }
        try? FileManager.default.removeItem(at: output)
        return nil
    }

    static func runPreset(_ input: URL,
                          presetName: String,
                          container: Container,
                          label: String,
                          limitBytes: Int64? = nil,
                          report: @escaping Reporter) async -> URL? {
        await export(asset: AVURLAsset(url: input),
                     presetName: presetName,
                     preferred: container.fileType,
                     input: input,
                     label: label,
                     limitBytes: limitBytes,
                     report: report)
    }

    // MARK: - Drop the audio track

    static func runStripAudio(_ input: URL,
                              label: String,
                              report: @escaping Reporter) async -> URL? {
        let asset = AVURLAsset(url: input)
        do {
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else { return nil }
            let duration = try await asset.load(.duration)
            let composition = AVMutableComposition()
            guard let target = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            try target.insertTimeRange(CMTimeRange(start: .zero, duration: duration),
                                       of: track, at: .zero)
            target.preferredTransform = try await track.load(.preferredTransform)
            return await export(asset: composition,
                                presetName: AVAssetExportPresetPassthrough,
                                preferred: .mp4,
                                input: input,
                                label: label,
                                limitBytes: nil,
                                report: report)
        } catch {
            return nil
        }
    }

    // MARK: - One frame as PNG

    static func runStillFrame(_ input: URL) async -> URL? {
        let asset = AVURLAsset(url: input)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        do {
            let duration = try await asset.load(.duration)
            let time = CMTimeMultiplyByFloat64(duration, multiplier: 0.33)
            let (image, _) = try await generator.image(at: time)
            let output = Converter.output(for: input, ext: "png")
            guard let destination = CGImageDestinationCreateWithURL(
                output as CFURL, "public.png" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                try? FileManager.default.removeItem(at: output)
                return nil
            }
            return output
        } catch {
            return nil
        }
    }

    // MARK: - AAC at a real bitrate

    /// AVAudioFile ignores AVEncoderBitRateKey and encodes AAC in a VBR quality
    /// mode, which on dense material overshoots the asked-for rate by 2x. A
    /// reader/writer pair does honour it, so a petal labelled "256k" means it.
    static func runAudioAAC(_ input: URL, bitrate: Int) async -> URL? {
        let asset = AVURLAsset(url: input)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            return nil
        }

        var channels = 2
        var sampleRate = 44_100.0
        if let descriptions = try? await track.load(.formatDescriptions),
           let description = descriptions.first,
           let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
            channels = Int(basic.mChannelsPerFrame)
            sampleRate = basic.mSampleRate
        }
        // AAC needs an explicit channel layout past stereo; not handled here.
        guard channels >= 1, channels <= 2, sampleRate > 0 else { return nil }

        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(readerOutput) else { return nil }
        reader.add(readerOutput)

        let output = Converter.output(for: input, ext: "m4a")
        guard let writer = try? AVAssetWriter(outputURL: output, fileType: .m4a) else { return nil }
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitrate > 0 ? bitrate : 256_000
        ])
        writerInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(writerInput) else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        writer.add(writerInput)

        guard writer.startWriting(), reader.startReading() else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        writer.startSession(atSourceTime: .zero)

        var failed = false
        while true {
            if !writerInput.isReadyForMoreMediaData {
                try? await Task.sleep(nanoseconds: 3_000_000)
                continue
            }
            guard let sample = readerOutput.copyNextSampleBuffer() else { break }
            if !writerInput.append(sample) { failed = true; break }
        }
        writerInput.markAsFinished()

        if failed || reader.status == .failed {
            writer.cancelWriting()
            reader.cancelReading()
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        reader.cancelReading()
        if writer.status == .completed { return output }
        try? FileManager.default.removeItem(at: output)
        return nil
    }

    // MARK: - Audio, through CoreAudio

    static func runAudioNative(_ input: URL, format: AudioOut, bitrate: Int) -> URL? {
        guard let source = try? AVAudioFile(forReading: input) else { return nil }
        let processing = source.processingFormat

        var settings: [String: Any] = [
            AVSampleRateKey: processing.sampleRate,
            AVNumberOfChannelsKey: processing.channelCount
        ]
        switch format {
        case .wav:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 24
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = false
            settings[AVLinearPCMIsNonInterleaved] = false
        case .aiff:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 24
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = true
            settings[AVLinearPCMIsNonInterleaved] = false
        case .m4a:
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = bitrate > 0 ? bitrate : 256_000
        }

        let output = Converter.output(for: input, ext: format.ext)
        guard let destination = try? AVAudioFile(forWriting: output, settings: settings) else {
            return nil
        }

        let chunk: AVAudioFrameCount = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: chunk) else {
            return nil
        }

        while source.framePosition < source.length {
            do {
                try source.read(into: buffer, frameCount: chunk)
            } catch {
                break
            }
            guard buffer.frameLength > 0 else { break }
            do {
                try destination.write(from: buffer)
            } catch {
                try? FileManager.default.removeItem(at: output)
                return nil
            }
        }
        return output
    }
}
