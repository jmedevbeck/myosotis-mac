import Foundation
import Speech
import AVFoundation

/// Speech to text, on the machine.
///
/// `requiresOnDeviceRecognition` is set and never relaxed. Without it the
/// Speech framework is free to send the audio to Apple's servers, and a
/// converter that works offline must not start uploading the user's files
/// because a language pack is missing. When on-device recognition is not
/// available for a language, the petal says so and writes nothing.
enum SpeechJobs {

    /// Longest a single file may take before we give up. A stuck recognition
    /// task has no error and no end, and it would wedge the petal for good.
    private static let timeout: TimeInterval = 600

    // MARK: - Availability

    static func locale(_ identifier: String?) -> Locale {
        guard let identifier else { return Locale.current }
        return Locale(identifier: identifier)
    }

    /// On-device only, so this is also the answer to "can this run offline".
    static func canTranscribe(_ identifier: String? = nil) -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: locale(identifier)) else { return false }
        return recognizer.supportsOnDeviceRecognition
    }

    /// The first run puts up the system prompt. Later runs return at once.
    static func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .denied, .restricted: return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        @unknown default: return false
        }
    }

    // MARK: - The job

    enum Failure: Error, Equatable {
        case notAuthorized
        case unavailableOffline(String)
        case noSpeech
        case failed

        var message: String {
            switch self {
            case .notAuthorized:
                return L("Transcription: speech recognition access refused")
            case let .unavailableOffline(language):
                return L("Transcription: « %@ » is not installed for offline use", language)
            case .noSpeech:
                return L("Transcription: no speech recognised")
            case .failed:
                return L("Transcription failed")
            }
        }
    }

    static func transcribe(_ url: URL,
                           localeID: String?,
                           srt: Bool,
                           to output: URL,
                           report: @escaping Converter.Reporter) async
        -> Result<URL, Failure> {

        let wanted = locale(localeID)
        guard let recognizer = SFSpeechRecognizer(locale: wanted),
              recognizer.supportsOnDeviceRecognition else {
            let name = wanted.localizedString(forIdentifier: wanted.identifier)
                ?? wanted.identifier
            return .failure(.unavailableOffline(name))
        }
        guard await authorize() else { return .failure(.notAuthorized) }

        // A movie goes through an audio-only export first. Handing the video
        // file straight to Speech works sometimes and fails silently others,
        // depending on the container.
        var audio = url
        var temporary: URL?
        if MediaKind.of(url) == .video {
            report(L("Extracting the audio…"))
            guard let extracted = await extractAudio(url) else { return .failure(.failed) }
            audio = extracted
            temporary = extracted
        }
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }

        report(L("Transcribing…"))
        guard let transcription = await recognize(audio, with: recognizer) else {
            return .failure(.failed)
        }
        guard !transcription.segments.isEmpty else { return .failure(.noSpeech) }

        let text = srt ? subtitles(from: transcription) : transcription.formattedString
        guard !text.isEmpty,
              (try? text.write(to: output, atomically: true, encoding: .utf8)) != nil else {
            return .failure(.failed)
        }
        return .success(output)
    }

    // MARK: - Recognition

    /// One final result, or nil. The continuation is guarded because a
    /// recognition task can report an error *after* a final result, and
    /// resuming twice is a crash.
    private static func recognize(_ url: URL,
                                  with recognizer: SFSpeechRecognizer) async
        -> SFTranscription? {

        // Holds the task and the "already answered" flag behind one lock, so
        // the callback and the watchdog can race without resuming twice --
        // which would be a crash, not a bug you get to see twice.
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            private var task: SFSpeechRecognitionTask?

            func keep(_ task: SFSpeechRecognitionTask?) {
                lock.lock(); defer { lock.unlock() }
                self.task = task
            }

            /// Returns true to the first caller only, and cancels the task.
            func claim() -> Bool {
                lock.lock()
                if done { lock.unlock(); return false }
                done = true
                let running = task
                task = nil
                lock.unlock()
                running?.cancel()
                return true
            }
        }
        let box = Box()

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        return await withCheckedContinuation { continuation in
            box.keep(recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    if box.claim() { continuation.resume(returning: result.bestTranscription) }
                    return
                }
                if error != nil, box.claim() { continuation.resume(returning: nil) }
            })
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if box.claim() { continuation.resume(returning: nil) }
            }
        }
    }

    // MARK: - Audio extraction

    private static func extractAudio(_ url: URL) async -> URL? {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("myosotis-speech-\(UUID().uuidString).m4a")
        session.outputURL = target
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed,
              FileManager.default.fileExists(atPath: target.path) else {
            try? FileManager.default.removeItem(at: target)
            return nil
        }
        return target
    }

    // MARK: - SRT

    /// Longest a cue may run, and widest it may get. Both are the usual
    /// subtitling limits: about 42 characters a line, two lines, a few seconds.
    private static let cueSeconds: TimeInterval = 5.5
    private static let cueCharacters = 84

    /// Segments carry a timestamp and a duration each, so cues are built by
    /// grouping them -- broken at a sentence end where there is one, otherwise
    /// at the length or duration limit.
    static func subtitles(from transcription: SFTranscription) -> String {
        var cues: [(start: TimeInterval, end: TimeInterval, text: String)] = []
        var words: [String] = []
        var start: TimeInterval = 0
        var end: TimeInterval = 0

        func flush() {
            guard !words.isEmpty else { return }
            cues.append((start, max(end, start + 0.4), words.joined(separator: " ")))
            words = []
        }

        for segment in transcription.segments {
            if words.isEmpty { start = segment.timestamp }
            words.append(segment.substring)
            end = segment.timestamp + segment.duration

            let long = (end - start) >= cueSeconds
            let wide = words.joined(separator: " ").count >= cueCharacters
            let sentenceEnd = segment.substring.last.map { ".!?…".contains($0) } ?? false
            if long || wide || sentenceEnd { flush() }
        }
        flush()

        return cues.enumerated().map { index, cue in
            "\(index + 1)\n\(stamp(cue.start)) --> \(stamp(cue.end))\n\(cue.text)\n"
        }.joined(separator: "\n")
    }

    /// SRT wants HH:MM:SS,mmm — a comma, not a dot.
    static func stamp(_ seconds: TimeInterval) -> String {
        let total = max(0, seconds)
        let hours = Int(total) / 3600
        let minutes = (Int(total) % 3600) / 60
        let secs = Int(total) % 60
        let milliseconds = Int(((total - total.rounded(.down)) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", hours, minutes, secs,
                      min(milliseconds, 999))
    }
}
