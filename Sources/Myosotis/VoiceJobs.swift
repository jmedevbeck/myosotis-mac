import AppKit
import AVFoundation
import NaturalLanguage
import PDFKit

/// Text to speech, on the machine: the reverse of `SpeechJobs`.
///
/// The voices are the ones macOS already has for VoiceOver and Spoken
/// Content. Nothing is sent anywhere and nothing is downloaded: a voice that
/// is not installed is reported, not fetched.
enum VoiceJobs {

    // MARK: - Voices

    /// Bells, Bad News, Boing and the rest are jokes, and the Eloquence
    /// voices are a 1990s synthesiser kept for screen-reader users who are
    /// used to it. Neither is what someone means by "read this to me", so they
    /// are only used when a language has nothing else.
    private static func isOddity(_ voice: AVSpeechSynthesisVoice) -> Bool {
        voice.identifier.contains(".speech.synthesis.voice.")
            || voice.identifier.contains("eloquence")
    }

    /// The best installed voice for a language: premium, then enhanced, then
    /// the system's own pick among the rest. `language` is "fr" or "fr-FR".
    static func voice(for language: String) -> AVSpeechSynthesisVoice? {
        let prefix = String(language.prefix(2)).lowercased()
        let all = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix(prefix) }
        guard !all.isEmpty else { return nil }
        let preferred = AVSpeechSynthesisVoice(language: language)?.identifier
        return all.max { a, b in
            rank(a, exact: language, preferred: preferred)
                .lexicographicallyPrecedes(rank(b, exact: language, preferred: preferred))
        }
    }

    private static func rank(_ voice: AVSpeechSynthesisVoice,
                             exact: String, preferred: String?) -> [Int] {
        [isOddity(voice) ? 0 : 1,
         voice.quality.rawValue,
         voice.language.caseInsensitiveCompare(exact) == .orderedSame ? 1 : 0,
         voice.identifier == preferred ? 1 : 0]
    }

    static func canSpeak(_ language: String) -> Bool {
        voice(for: language) != nil
    }

    /// True when the language has a voice but only a basic one, which is
    /// worth saying: the difference with a premium voice is large, and the
    /// download is one click away in System Settings.
    static func onlyBasicVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        voice.quality == .default
    }

    // MARK: - The job

    enum Failure: Error, Equatable {
        case noText
        case noVoice(String)
        case failed

        var message: String {
            switch self {
            case .noText:
                return L("Read aloud: no text in this file")
            case let .noVoice(language):
                return L("Read aloud: no « %@ » voice installed", language)
            case .failed:
                return L("Read aloud failed")
            }
        }
    }

    struct Spoken: Equatable {
        let url: URL
        let voice: String
        let basic: Bool
    }

    /// The text of anything the document and PDF rings accept.
    @MainActor
    static func text(of url: URL) -> String? {
        if url.pathExtension.lowercased() == "pdf" {
            return PDFDocument(url: url)?.string
        }
        return PDFJobs.plainText(url)
    }

    static func speak(_ url: URL,
                      localeID: String?,
                      to output: URL,
                      report: @escaping Converter.Reporter) async -> Result<Spoken, Failure> {
        guard let raw = await MainActor.run(body: { text(of: url) }) else {
            return .failure(.noText)
        }
        let words = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return .failure(.noText) }

        let language = localeID ?? detectLanguage(words) ?? Locale.current.identifier
        guard let chosen = voice(for: language) else {
            let name = Locale.current.localizedString(forLanguageCode: String(language.prefix(2)))
                ?? language
            return .failure(.noVoice(name))
        }

        let chunks = chunked(words)
        let writer = Writer(output: output)
        for (index, chunk) in chunks.enumerated() {
            report(L("Reading aloud… %d %%", index * 100 / chunks.count))
            let utterance = AVSpeechUtterance(string: chunk)
            utterance.voice = chosen
            guard await writer.speak(utterance) else {
                writer.close()
                try? FileManager.default.removeItem(at: output)
                return .failure(.failed)
            }
        }
        guard writer.close() else {
            try? FileManager.default.removeItem(at: output)
            return .failure(.failed)
        }
        return .success(Spoken(url: output, voice: chosen.name, basic: onlyBasicVoice(chosen)))
    }

    /// From the first few thousand characters: enough to be sure, and a long
    /// book does not need to be read twice to know what language it is in.
    static func detectLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(4_000)))
        return recognizer.dominantLanguage?.rawValue
    }

    /// Paragraphs, packed up to a size the synthesiser handles in one go. One
    /// utterance for a whole book works on paper and stalls in practice; this
    /// also gives the progress line something to count.
    static func chunked(_ text: String, limit: Int = 1_500) -> [String] {
        var chunks: [String] = []
        var current = ""
        for paragraph in text.components(separatedBy: .newlines) {
            let line = paragraph.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if !current.isEmpty, current.count + line.count > limit {
                chunks.append(current)
                current = ""
            }
            current += current.isEmpty ? line : "\n" + line
            // One paragraph longer than the limit is cut at sentence ends.
            while current.count > limit * 2 {
                let head = String(current.prefix(limit))
                let cut = head.range(of: ". ", options: .backwards)?.upperBound ?? head.endIndex
                chunks.append(String(current[..<cut]))
                current = String(current[cut...])
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    // MARK: - Writing the audio

    /// Holds the synthesiser, the file and the "already answered" flag. The
    /// synthesiser calls back on a queue of its own, and an utterance can end
    /// with an empty buffer, with nothing at all, or -- for a voice that is
    /// listed but not really installed -- never. The watchdog covers the last
    /// case: a petal that never returns is worse than one that says it failed.
    private final class Writer: @unchecked Sendable {
        private let synthesizer = AVSpeechSynthesizer()
        private let output: URL
        private let lock = NSLock()
        private var file: AVAudioFile?
        private var failed = false
        private var frames: AVAudioFramePosition = 0

        /// Seconds without a single buffer before an utterance is given up.
        private static let silence: TimeInterval = 20

        init(output: URL) { self.output = output }

        func speak(_ utterance: AVSpeechUtterance) async -> Bool {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                let state = Pending(continuation)
                synthesizer.write(utterance) { [weak self] buffer in
                    guard let self else { return state.finish(false) }
                    state.touch()
                    guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                    if pcm.frameLength == 0 { return state.finish(true) }
                    if !self.append(pcm) { state.finish(false) }
                }
                state.watch(Self.silence)
            }
        }

        private func append(_ buffer: AVAudioPCMBuffer) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !failed else { return false }
            do {
                if file == nil {
                    let format = buffer.format
                    let channels = format.channelCount
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: format.sampleRate,
                        AVNumberOfChannelsKey: channels,
                        AVEncoderBitRateKey: AVJobs.aacBitrate(64_000,
                                                               sampleRate: format.sampleRate,
                                                               channels: channels),
                    ]
                    file = try AVAudioFile(forWriting: output, settings: settings,
                                           commonFormat: format.commonFormat,
                                           interleaved: format.isInterleaved)
                }
                try file?.write(from: buffer)
                frames += AVAudioFramePosition(buffer.frameLength)
                return true
            } catch {
                failed = true
                return false
            }
        }

        /// Flushes the file. False when nothing usable was written.
        @discardableResult
        func close() -> Bool {
            lock.lock(); defer { lock.unlock() }
            // AVAudioFile writes its trailer when it goes away.
            file = nil
            return !failed && frames > 0
        }
    }

    /// One utterance's continuation, resumed exactly once.
    private final class Pending: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        private var last = Date()

        init(_ continuation: CheckedContinuation<Bool, Never>) {
            self.continuation = continuation
        }

        func touch() {
            lock.lock(); last = Date(); lock.unlock()
        }

        func finish(_ ok: Bool) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: ok)
        }

        func watch(_ silence: TimeInterval) {
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let open = self.continuation != nil
                let quiet = Date().timeIntervalSince(self.last)
                self.lock.unlock()
                guard open else { return }
                if quiet > silence { self.finish(false) } else { self.watch(silence) }
            }
        }
    }
}
