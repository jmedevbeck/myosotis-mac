import AppKit
import ImageIO
import AVFoundation

/// Dispatches a petal to the right worker. Never touches the source file:
/// results land next to it, or in ~/Downloads when that folder is read-only.
enum Converter {

    struct Outcome {
        var done: Int = 0
        var failed: Int = 0
        var message: String = ""
        /// The files this job actually ate, when that is not the selection it
        /// was handed. nil means "exactly the URLs passed in", which is the
        /// normal case.
        ///
        /// This exists for one reason: the originals policy. A sequence petal
        /// is given one dragged frame and quietly pulls in its 199 siblings;
        /// dropping a folder on it does the same from inside the folder. The
        /// policy then used to act on the drag instead of on the job, so
        /// "Originals → Trash" took the single frame and left a hole in the
        /// take, or took the whole folder including files no one had touched.
        var consumed: [URL]?
    }

    typealias Reporter = (String) -> Void

    /// Set by the app so an open shelf panel redraws after a petal adds to it.
    /// The converter must not know what a panel is, so it is a hook, not a call.
    @MainActor static var shelfDidChange: (() -> Void)?

    // MARK: - Capability

    private static let writableTypes: Set<String> = {
        guard let ids = CGImageDestinationCopyTypeIdentifiers() as? [String] else { return [] }
        return Set(ids)
    }()

    static func canWrite(_ type: ImageType) -> Bool {
        writableTypes.contains(type.identifier)
    }

    /// Myosotis runs ffmpeg with its own Accessibility permission, so where
    /// the binary comes from is a security question and not a convenience one.
    /// A path is refused when the binary or the folder holding it is writable
    /// by *everyone*: `/usr/local/bin` is world-writable on a fair number of
    /// machines that never meant it to be, and anything dropped there would be
    /// launched by this app on the next conversion. Homebrew and MacPorts
    /// install user-owned but not world-writable, so nothing normal is lost.
    static func trustworthyTool(at path: String) -> Bool {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: path) else { return false }
        // What ships inside the bundle is covered by the signature.
        if let bundled = Bundle.main.bundlePath as String?,
           path.hasPrefix(bundled) { return true }
        for step in [path, (path as NSString).deletingLastPathComponent] {
            guard let mode = (try? fm.attributesOfItem(atPath: step))?[.posixPermissions]
                    as? NSNumber else { return false }
            // o+w
            if mode.int16Value & 0o002 != 0 { return false }
        }
        return true
    }

    static let ffmpegPath: String? = {
        let candidates = [
            Bundle.main.url(forResource: "ffmpeg", withExtension: nil)?.path,
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/opt/local/bin/ffmpeg"
        ].compactMap { $0 }
        return candidates.first { trustworthyTool(at: $0) }
    }()

    /// The encoders this ffmpeg was built with, read once. Builds differ:
    /// Homebrew's ffmpeg 9.1 has no libwebp, for one.
    static let ffmpegEncoders: Set<String> = {
        guard let path = ffmpegPath else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["-hide_banner", "-encoders"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // Lines read « V....D libx264  description »: the name is the second word.
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        return Set(lines.compactMap { line in
            let words = line.split(separator: " ")
            guard words.count >= 2, words[0].count == 6, !words[0].contains("=") else { return nil }
            return String(words[1])
        })
    }()

    /// ffmpeg opens what its *input file* tells it to: a crafted playlist or
    /// concat list can name an http:// target and turn a local conversion into
    /// a fetch. The files here always come off the disk, so the list of
    /// protocols it may use is cut down to match.
    static let safeProtocols: [String] = ["-protocol_whitelist", "file,crypto,data"]

    // MARK: - Entry point

    static func perform(_ petal: Petal,
                        on urls: [URL],
                        report: @escaping Reporter,
                        completion: @escaping (Outcome) -> Void) {
        let relay: Reporter = { text in
            DispatchQueue.main.async { report(text) }
        }
        Task.detached(priority: .userInitiated) {
            let outcome = await execute(petal, on: urls, report: relay)
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    /// Also the entry point used by `--selftest`.
    static func execute(_ petal: Petal,
                        on urls: [URL],
                        report: @escaping Reporter) async -> Outcome {
        var outcome = await run(petal, on: urls, report: report)
        // Only after the whole job succeeded, and only for a petal that really
        // replaces its source. Anything else keeps the file, whatever the
        // setting says.
        guard Settings.originals != .keep,
              petal.action.replacesSource,
              outcome.failed == 0, outcome.done > 0 else { return outcome }
        // What the job ate, not what the mouse was holding.
        if let note = await Originals.dispose(outcome.consumed ?? urls,
                                              producing: petal.label) {
            outcome.message += " · \(note)"
        }
        return outcome
    }

    private static func run(_ petal: Petal,
                            on urls: [URL],
                            report: @escaping Reporter) async -> Outcome {
        // Several shots, one folder each: one after the other. Only the first
        // used to be read, and nothing said so.
        if petal.action.isSequence, urls.count > 1,
           urls.allSatisfy({ (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?
               .isDirectory == true }) {
            var total = Outcome()
            var messages: [String] = []
            var consumed: [URL] = []
            for shot in urls {
                let one = await run(petal, on: [shot], report: report)
                total.done += one.done
                total.failed += one.failed
                consumed += one.consumed ?? []
                messages.append(one.message)
            }
            total.consumed = consumed
            total.message = summary(total, verb: petal.label, lastOutput: nil,
                                    total: total.done + total.failed)
            // This one writes no file: what it says is the whole result.
            if case .sequenceReport = petal.action {
                total.message = messages.joined(separator: " — ")
            }
            return total
        }
        switch petal.action {

        case let .image(type, quality, maxWidth, strip):
            return ImageJobs.run(urls, type: type, quality: quality,
                                 maxWidth: maxWidth, strip: strip)

        case let .avPreset(name, container):
            return await each(urls, verb: petal.label) { url in
                await AVJobs.runPreset(url, presetName: name, container: container,
                                       label: petal.label, report: report)
            }

        case let .avSizeLimited(megabytes):
            let bytes = Int64(megabytes) * 1_000_000
            return await each(urls, verb: petal.label) { url in
                await AVJobs.runPreset(url, presetName: AVAssetExportPresetHighestQuality,
                                       container: .mp4, label: petal.label,
                                       limitBytes: bytes, report: report)
            }

        case .avStripAudio:
            return await each(urls, verb: petal.label) { url in
                await AVJobs.runStripAudio(url, label: petal.label, report: report)
            }

        case .avAudioOnly:
            return await each(urls, verb: petal.label) { url in
                await AVJobs.runPreset(url, presetName: AVAssetExportPresetAppleM4A,
                                       container: .m4a, label: petal.label, report: report)
            }

        case .avStillFrame:
            return await each(urls, verb: petal.label) { url in
                await AVJobs.runStillFrame(url)
            }

        case let .audioNative(format, bitrate):
            if case .m4a = format {
                return await each(urls, verb: "M4A") { url in
                    await AVJobs.runAudioAAC(url, bitrate: bitrate)
                }
            }
            return await each(urls, verb: format.ext.uppercased()) { url in
                AVJobs.runAudioNative(url, format: format, bitrate: bitrate)
            }

        case let .sequenceMovie(codec, fps, maxWidth):
            guard let sequence = FrameSequence.detect(from: urls) else { return noSequence }
            guard sequence.isNativelyReadable else { return dpxNeedsFFmpeg }
            let result = await SequenceJobs.encode(sequence, codec: codec, fps: fps,
                                                   maxWidth: maxWidth, label: petal.label,
                                                   report: report)
            guard let url = result.url else {
                return Outcome(failed: 1, message: L("%@ failed", petal.label))
            }
            var detail = "\(sequence.count) images"
            if codec == .proRes4444 { detail += result.deep ? ", 16 bits" : ", 8 bits" }
            if !sequence.missing.isEmpty { detail += ", \(sequence.missing.count) trou(s)" }
            return Outcome(done: 1,
                           message: "\(petal.label) → \(url.lastPathComponent) · \(detail)",
                           consumed: sequence.urls)

        case let .sequenceStills(type, deep):
            guard let sequence = FrameSequence.detect(from: urls) else { return noSequence }
            guard sequence.isNativelyReadable else { return dpxNeedsFFmpeg }
            var outcome = SequenceJobs.stills(sequence, type: type, deep: deep,
                                              label: petal.label, report: report)
            outcome.consumed = sequence.urls
            return outcome

        case .sequenceFirstFrame:
            guard let sequence = FrameSequence.detect(from: urls) else { return noSequence }
            guard sequence.isNativelyReadable else { return dpxNeedsFFmpeg }
            let single = FrameSequence(directory: sequence.directory,
                                       prefix: sequence.prefix,
                                       ext: sequence.ext,
                                       padding: sequence.padding,
                                       frames: [sequence.firstFrame],
                                       urls: [sequence.urls[0]])
            return SequenceJobs.stills(single, type: .png, deep: true,
                                       label: petal.label, report: report)

        case .sequenceContactSheet:
            guard let sequence = FrameSequence.detect(from: urls) else { return noSequence }
            guard sequence.isNativelyReadable else { return dpxNeedsFFmpeg }
            guard let url = SequenceJobs.contactSheet(sequence) else {
                return Outcome(failed: 1, message: L("Sheet failed"))
            }
            return Outcome(done: 1, message: L("Sheet → %@", url.lastPathComponent))

        case .sequenceReport:
            guard let sequence = FrameSequence.detect(from: urls) else { return noSequence }
            return Outcome(done: 1, message: SequenceJobs.gapReport(sequence))

        case let .sequenceFFmpeg(ext, args, fps):
            guard let sequence = FrameSequence.detect(from: urls) else { return noSequence }
            return runSequenceFFmpeg(sequence, ext: ext, args: args, fps: fps, verb: petal.label)

        case let .ffmpeg(ext, args):
            return await runFFmpeg(urls, ext: ext, args: args,
                                   verb: petal.label, report: report)

        case let .pdfFromImages(paper):
            // One PDF for the whole selection: gathering the pages is the point.
            guard let first = urls.first else { return Outcome() }
            let stem = urls.count == 1
                ? first.deletingPathExtension().lastPathComponent
                : first.deletingLastPathComponent().lastPathComponent
            let target = output(in: destinationDirectory(for: first),
                                base: stem.isEmpty ? "images" : stem, ext: "pdf")
            guard let written = PDFJobs.imagesToPDF(urls, paper: paper, to: target) else {
                return Outcome(failed: urls.count, message: L("PDF failed"))
            }
            return Outcome(done: urls.count,
                           message: L("PDF %@ → %@ · %d page(s)", paper.label, written.lastPathComponent, urls.count))

        case let .pdfFromDocument(paper):
            return await each(urls, verb: "PDF \(paper.label)") { url in
                let target = output(for: url, ext: "pdf")
                return await MainActor.run {
                    PDFJobs.documentToPDF(url, paper: paper, to: target)
                }
            }

        case let .webPDF(paper):
            let verb = paper.map { "PDF \($0.label)" } ?? L("Full page")
            return await each(urls, verb: verb) { url in
                let target = output(for: url, ext: "pdf")
                return await WebJobs.pdf(url, paper: paper, to: target)
            }

        case let .svgRaster(type, width, scale):
            // Le nom porte la taille quand c'est elle qu'on a demandée : trois
            // tailles d'un même dessin dans un dossier, « logo (1).png » et
            // « logo (2).png » ne disent rien de laquelle est laquelle.
            let suffix = width.map { " \($0)" } ?? ""
            return await each(urls, verb: width.map { "\($0) px" }
                                        ?? String(format: "%g×", scale)) { url in
                let base = url.deletingPathExtension().lastPathComponent
                let target = self.output(in: destinationDirectory(for: url),
                                         base: base + suffix, ext: type.ext)
                return await WebJobs.rasterize(url, type: type, width: width,
                                               scale: scale, to: target)
            }

        case let .webImage(type, width):
            // The width goes in the name. Three captures of one page at three
            // widths are three different things, and "page (1).png,
            // page (2).png" would say nothing about which is which.
            return await each(urls, verb: "\(width) px") { url in
                let base = url.deletingPathExtension().lastPathComponent
                let target = self.output(in: destinationDirectory(for: url),
                                         base: "\(base) \(width)", ext: type.ext)
                return await WebJobs.image(url, type: type, width: width, to: target)
            }

        case let .documentText(format):
            return await each(urls, verb: format.ext.uppercased()) { url in
                let target = output(for: url, ext: format.ext)
                return await MainActor.run {
                    PDFJobs.documentToText(url, format: format, to: target)
                }
            }

        case let .pdfPages(type, dpi, onlyFirst):
            var outcome = Outcome()
            var lastOutput: URL?
            for url in urls {
                let written = PDFJobs.pdfToImages(url, type: type, dpi: dpi,
                                                  onlyFirst: onlyFirst)
                if written.isEmpty {
                    outcome.failed += 1
                } else {
                    outcome.done += written.count
                    lastOutput = written.last
                }
            }
            if outcome.done > 1 {
                outcome.message = L("%@ → %d images", petal.label, outcome.done)
            } else {
                outcome.message = summary(outcome, verb: petal.label,
                                          lastOutput: lastOutput, total: urls.count)
            }
            return outcome

        case let .pdfCompress(dpi, quality):
            return shrinkEach(urls, verb: petal.label) { url, target in
                PDFJobs.compressPDF(url, dpi: dpi, quality: quality, to: target)
            }

        case let .pdfLighten(dpi, quality):
            return shrinkEach(urls, verb: petal.label) { url, target in
                PDFJobs.lightenPDF(url, dpi: dpi, quality: quality, to: target)
            }

        case .pdfMerge:
            guard let first = urls.first else { return Outcome() }
            guard urls.count > 1 else {
                return Outcome(failed: 1, message: L("Merge: at least two PDFs are needed"))
            }
            let folder = destinationDirectory(for: first)
            let target = output(in: folder, base: "fusion", ext: "pdf")
            guard let merged = PDFJobs.mergePDFs(urls, to: target) else {
                return Outcome(failed: urls.count, message: L("Merge failed"))
            }
            let pages = PDFJobs.pageCount(merged) ?? 0
            return Outcome(done: urls.count,
                           message: L("Merge → %@ · %d pages", merged.lastPathComponent, pages))

        case .pdfTextLayer:
            let outcome = await each(urls, verb: "TXT") { url in
                PDFJobs.pdfText(url, to: output(for: url, ext: "txt"))
            }
            if outcome.done == 0, outcome.failed > 0 {
                return Outcome(failed: outcome.failed,
                               message: L("No text layer: this PDF is an image"))
            }
            return outcome

        case let .iconSet(ico):
            return await each(urls, verb: petal.label) { url in
                IconJobs.run(url, ico: ico)
            }

        case let .animatedGIF(fps, width):
            return await runAnimatedGIF(urls, fps: fps, width: width,
                                        label: petal.label, report: report)

        case let .transcribe(srt, localeID):
            var outcome = Outcome()
            var last: URL?
            var failure: SpeechJobs.Failure?
            for url in urls {
                let target = output(for: url, ext: srt ? "srt" : "txt")
                switch await SpeechJobs.transcribe(url, localeID: localeID, srt: srt,
                                                   to: target, report: report) {
                case let .success(written):
                    outcome.done += 1
                    last = written
                case let .failure(reason):
                    outcome.failed += 1
                    failure = reason
                }
            }
            // A refusal has a reason worth saying -- "échec" would hide that the
            // language simply is not installed for offline use.
            if outcome.done == 0, let failure {
                outcome.message = failure.message
            } else {
                outcome.message = summary(outcome, verb: petal.label,
                                          lastOutput: last, total: urls.count)
            }
            return outcome

        case let .speak(localeID):
            var outcome = Outcome()
            var last: VoiceJobs.Spoken?
            var failure: VoiceJobs.Failure?
            for url in urls {
                let target = output(for: url, ext: "m4a")
                switch await VoiceJobs.speak(url, localeID: localeID, to: target, report: report) {
                case let .success(spoken):
                    outcome.done += 1
                    last = spoken
                case let .failure(reason):
                    outcome.failed += 1
                    failure = reason
                }
            }
            if outcome.done == 0, let failure {
                outcome.message = failure.message
            } else {
                outcome.message = summary(outcome, verb: petal.label,
                                          lastOutput: last?.url, total: urls.count)
                if let last {
                    outcome.message += " · " + last.voice
                    // Worth saying every time: the fix is one download away.
                    if last.basic { outcome.message += " · " + L("basic voice") }
                }
            }
            return outcome

        case let .data(format):
            var outcome = Outcome()
            var last: URL?
            var failure: DataJobs.Failure?
            for url in urls {
                let stem = url.deletingPathExtension().lastPathComponent
                // Same extension in and out (CSV → CSV for Excel, JSON
                // re-indented): say what changed rather than "(1)".
                var base = stem
                if case .csv(_, true) = format { base += " excel" }
                else if case .json(false) = format { base += " min" }
                let target = Converter.output(in: destinationDirectory(for: url),
                                              base: base, ext: format.ext)
                switch DataJobs.convert(url, to: format, output: target) {
                case let .success(written):
                    outcome.done += 1
                    last = written
                case let .failure(reason):
                    outcome.failed += 1
                    failure = reason
                }
            }
            if outcome.done == 0, let failure {
                outcome.message = failure.message
            } else {
                outcome.message = summary(outcome, verb: petal.label,
                                          lastOutput: last, total: urls.count)
            }
            return outcome

        case let .dataURI(style):
            let uris = urls.compactMap { DataJobs.dataURI($0, style: style) }
            guard !uris.isEmpty else {
                return Outcome(failed: urls.count,
                               message: L("Data URI: file too large (over 10 MB)"))
            }
            let text = uris.joined(separator: "\n")
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            let size = ByteCountFormatter.string(fromByteCount: Int64(text.utf8.count),
                                                 countStyle: .file)
            var message = L("Data URI copied · %@", size)
            if text.utf8.count > DataJobs.heavyURI {
                message += " · " + L("heavy to inline")
            }
            return Outcome(done: uris.count, failed: urls.count - uris.count, message: message)

        case .extract:
            var outcome = Outcome()
            var last: URL?
            var files = 0
            var refused = false
            for url in urls {
                switch Archives.extract(url, to: destinationDirectory(for: url)) {
                case let .ok(folder, count):
                    outcome.done += 1
                    files += count
                    last = folder
                case .tooBig:
                    outcome.failed += 1
                    refused = true
                case .failed:
                    outcome.failed += 1
                }
            }
            if outcome.done > 0, let last {
                outcome.message = L("Extracted → %@ · %d file(s)", last.lastPathComponent, files)
            } else if refused {
                // Said plainly: this one was stopped, it did not break.
                outcome.message = L("Extract: this archive unpacks to far more than its own size")
            } else {
                outcome.message = L("Extract failed (%d/%d)", outcome.failed, urls.count)
            }
            return outcome

        case .listArchive:
            guard let first = urls.first else { return Outcome() }
            guard let entries = Archives.list(first) else {
                return Outcome(failed: 1, message: L("List: unreadable archive"))
            }
            // The list goes to the clipboard, because a toast cannot hold it.
            let text = entries.joined(separator: "\n")
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            let head = entries.prefix(3).map {
                URL(fileURLWithPath: $0).lastPathComponent
            }.joined(separator: ", ")
            return Outcome(done: 1,
                           message: L("%d file(s) · %@… · list copied", entries.count, head))

        case .copyPath:
            let text = urls.map(\.path).joined(separator: "\n")
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            return Outcome(done: urls.count, message: L("Path copied"))

        case .copyFile:
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
            }
            return Outcome(done: urls.count, message: L("File copied"))

        case .zip:
            return runZip(urls)

        case .reveal:
            await MainActor.run {
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            }
            return Outcome(done: urls.count, message: L("Revealed in the Finder"))

        case .airDrop:
            let message = await MainActor.run { FileActions.airDrop(urls) }
            return Outcome(done: urls.count, message: message)

        case .moveTo:
            let result = await MainActor.run { FileActions.move(urls) }
            // A cancelled panel is neither a success nor a failure: nothing was
            // asked for in the end.
            guard result.moved > 0 || result.failed > 0 else {
                return Outcome(done: urls.count, message: result.message)
            }
            return Outcome(done: result.moved, failed: result.failed,
                           message: result.message)

        case .terminal:
            let message = await FileActions.openTerminal(urls)
            return Outcome(done: urls.count, message: message)

        case .shelve:
            let added = ShelfStore.add(urls)
            let total = ShelfStore.count
            await MainActor.run { shelfDidChange?() }
            if added == 0 {
                return Outcome(done: urls.count,
                               message: L("Already on the shelf · %d in all", total))
            }
            return Outcome(done: added,
                           message: L("On the shelf · %d file(s)", total))
        }
    }

    /// A GIF can come from a video, a frame sequence or a pile of stills, and
    /// the right source is whatever was dragged -- so the routing happens here
    /// rather than in three separate petals.
    private static func runAnimatedGIF(_ urls: [URL],
                                       fps: Int, width: Int,
                                       label: String,
                                       report: @escaping Reporter) async -> Outcome {
        guard let first = urls.first else { return Outcome() }

        if let sequence = FrameSequence.detect(from: urls) {
            guard sequence.isNativelyReadable else { return dpxNeedsFFmpeg }
            let target = output(in: destinationDirectory(for: sequence.anchor),
                                base: sequence.baseName, ext: "gif")
            guard let written = GIFJobs.fromSequence(sequence, fps: fps, width: width,
                                                     to: target, report: report) else {
                return Outcome(failed: 1, message: L("GIF failed"))
            }
            return Outcome(done: 1, message: L("GIF → %@", written.lastPathComponent),
                           consumed: sequence.urls)
        }

        // Several stills dragged together become the frames, in the order the
        // Finder handed them over.
        if urls.count > 1, MediaKind.of(first) == .image {
            let target = output(in: destinationDirectory(for: first),
                                base: first.deletingPathExtension().lastPathComponent,
                                ext: "gif")
            guard let written = GIFJobs.fromImages(urls, fps: fps, width: width,
                                                   to: target) else {
                return Outcome(failed: urls.count, message: L("GIF failed"))
            }
            return Outcome(done: urls.count,
                           message: L("GIF → %@ · %d images", written.lastPathComponent, urls.count))
        }

        return await each(urls, verb: label) { url in
            await GIFJobs.fromVideo(url, fps: fps, width: width,
                                    to: output(for: url, ext: "gif"), report: report)
        }
    }

    /// Runs a per-file job over the selection and builds the summary.
    private static func each(_ urls: [URL],
                             verb: String,
                             job: (URL) async -> URL?) async -> Outcome {
        var outcome = Outcome()
        var lastOutput: URL?
        for url in urls {
            if let output = await job(url) {
                outcome.done += 1
                lastOutput = output
            } else {
                outcome.failed += 1
            }
        }
        outcome.message = summary(outcome, verb: verb,
                                  lastOutput: lastOutput, total: urls.count)
        return outcome
    }

    /// For petals whose only promise is a smaller file. A result that is not
    /// smaller is deleted, not delivered: a "compressed" PDF heavier than its
    /// source is worse than nothing, and turning a text PDF into pictures can
    /// do exactly that. A file left alone is not counted as eaten either, so
    /// the originals policy cannot throw away the only copy.
    private static func shrinkEach(_ urls: [URL], verb: String,
                                   job: (URL, URL) -> URL?) -> Outcome {
        var outcome = Outcome()
        var lastOutput: URL?
        var shrunk: [URL] = []
        var notSmaller = 0
        for url in urls {
            guard let written = job(url, output(for: url, ext: "pdf")) else {
                outcome.failed += 1
                continue
            }
            let before = fileSize(url), after = fileSize(written)
            guard let before, let after, after < before else {
                try? FileManager.default.removeItem(at: written)
                notSmaller += 1
                continue
            }
            outcome.done += 1
            lastOutput = written
            shrunk.append(url)
        }
        outcome.consumed = shrunk
        if notSmaller == urls.count {
            outcome.message = L("%@: no smaller than the original, nothing written", verb)
        } else {
            outcome.message = summary(outcome, verb: verb, lastOutput: lastOutput,
                                      total: urls.count - notSmaller)
            if notSmaller > 0 {
                outcome.message += " · " + L("%d no smaller, left alone", notSmaller)
            }
        }
        return outcome
    }

    private static func fileSize(_ url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    // MARK: - Sequence helpers

    private static var noSequence: Outcome {
        Outcome(failed: 1, message: L("No sequence recognised here"))
    }

    private static var dpxNeedsFFmpeg: Outcome {
        Outcome(failed: 1, message: L("DPX: ImageIO cannot read it, ffmpeg is needed"))
    }

    /// A whole sequence in one ffmpeg call, via its printf pattern.
    /// ffmpeg stops at the first hole, which is what the gap check is for.
    private static func runSequenceFFmpeg(_ sequence: FrameSequence,
                                          ext: String,
                                          args: [String],
                                          fps: Int,
                                          verb: String) -> Outcome {
        guard let ffmpeg = ffmpegPath else {
            return Outcome(failed: 1, message: L("ffmpeg missing — brew install ffmpeg"))
        }
        let output = output(in: sequence.directory, base: sequence.baseName, ext: ext)
        let input = sequence.directory.appendingPathComponent(sequence.printfPattern).path

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        // Monté ligne par ligne, pas en une concaténation : le vérificateur de
        // types de Swift rend les armes sur une expression de cette taille --
        // pas chez moi, mais sur la version du compilateur qui tourne en
        // intégration continue, ce qui revient au même.
        var arguments: [String] = ["-hide_banner", "-nostdin", "-loglevel", "error"]
        arguments += safeProtocols
        arguments += ["-framerate", String(fps)]
        arguments += ["-start_number", String(sequence.firstFrame)]
        arguments += ["-i", input]
        arguments += args
        arguments.append(output.path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                return Outcome(done: 1,
                               message: L("%@ → %@ · %d images", verb, output.lastPathComponent, sequence.count),
                               consumed: sequence.urls)
            }
        } catch { }
        try? FileManager.default.removeItem(at: output)
        return Outcome(failed: 1, message: L("%@ failed", verb))
    }

    // MARK: - ffmpeg

    private static func runFFmpeg(_ urls: [URL],
                                  ext: String,
                                  args: [String],
                                  verb: String,
                                  report: @escaping Reporter) async -> Outcome {
        guard let ffmpeg = ffmpegPath else {
            return Outcome(failed: urls.count,
                           message: L("ffmpeg missing — brew install ffmpeg"))
        }
        var outcome = Outcome()
        var lastOutput: URL?
        for (index, url) in urls.enumerated() {
            if urls.count > 1 {
                report("\(verb) \(index + 1)/\(urls.count)")
            }
            let output = self.output(for: url, ext: ext)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: ffmpeg)
            var arguments: [String] = ["-hide_banner", "-nostdin", "-loglevel", "error"]
            arguments += safeProtocols
            arguments += ["-i", url.path]
            arguments += args
            arguments.append(output.path)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    outcome.done += 1
                    lastOutput = output
                } else {
                    outcome.failed += 1
                    try? FileManager.default.removeItem(at: output)
                }
            } catch {
                outcome.failed += 1
            }
        }
        outcome.message = summary(outcome, verb: verb,
                                  lastOutput: lastOutput, total: urls.count)
        return outcome
    }

    // MARK: - ZIP

    private static func runZip(_ urls: [URL]) -> Outcome {
        guard let first = urls.first else { return Outcome() }
        let parent = first.deletingLastPathComponent()
        let name = urls.count == 1
            ? first.deletingPathExtension().lastPathComponent
            : parent.lastPathComponent
        let output = unique(in: destinationDirectory(for: first),
                            base: name.isEmpty ? "archive" : name,
                            ext: "zip")

        // ditto keeps resource forks and is the right tool -- but `-c -k` takes
        // exactly one source, so a multi-file selection has to go through zip,
        // run from the shared parent folder so the archive holds plain names
        // instead of the whole path from the volume root.
        let process = Process()
        let sharedParent = urls.allSatisfy { $0.deletingLastPathComponent() == parent }
        if urls.count == 1 {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent",
                                 first.path, output.path]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            // "./" in front of every name. A file called "-T" or
            // "--unzip-command=…" is a perfectly legal file name, and zip reads
            // it as an option; the prefix makes it a path again. Info-ZIP has
            // no reliable "--" end-of-options marker, so this is the way.
            process.arguments = ["-r", "-X", "-q", output.path]
                + (sharedParent ? urls.map { "./" + $0.lastPathComponent }
                                : urls.map(\.path))
            if sharedParent { process.currentDirectoryURL = parent }
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                return Outcome(done: urls.count,
                               message: L("ZIP → %@", output.lastPathComponent))
            }
        } catch { }
        try? FileManager.default.removeItem(at: output)
        return Outcome(failed: urls.count, message: L("ZIP failed"))
    }

    // MARK: - Paths

    /// Where results go instead of "next to the source", for the one caller
    /// that needs it: a watched folder, which must not drop its output back
    /// into the folder it is watching or it would convert its own output for
    /// ever.
    ///
    /// Task-local rather than a stored property, so two conversions running at
    /// once cannot read each other's destination. Note that `perform` starts a
    /// *detached* task, which inherits no task-local values -- a caller that
    /// needs the override calls `execute` directly inside `withValue`.
    @TaskLocal static var destinationOverride: URL?

    static func destinationDirectory(for input: URL) -> URL {
        if let override = destinationOverride,
           FileManager.default.isWritableFile(atPath: override.path) {
            return override
        }
        let dir = input.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: dir.path) { return dir }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// The file a job should write to: same folder, same stem, new extension,
    /// never clobbering anything that is already there.
    static func output(for input: URL, ext: String) -> URL {
        unique(in: destinationDirectory(for: input),
               base: input.deletingPathExtension().lastPathComponent,
               ext: ext)
    }

    /// Same, for jobs that name their output after a whole sequence.
    static func output(in directory: URL, base: String, ext: String) -> URL {
        unique(in: directory, base: base, ext: ext)
    }

    private static func unique(in directory: URL, base: String, ext: String) -> URL {
        var candidate = directory.appendingPathComponent("\(base).\(ext)")
        var n = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base) (\(n)).\(ext)")
            n += 1
        }
        return candidate
    }

    // MARK: - Summary

    static func summary(_ outcome: Outcome,
                        verb: String,
                        lastOutput: URL?,
                        total: Int) -> String {
        if outcome.failed == 0, outcome.done == 1, let lastOutput {
            return "\(verb) → \(lastOutput.lastPathComponent)"
        }
        if outcome.failed == 0 {
            return L("%@ → %d files", verb, outcome.done)
        }
        if outcome.done == 0 {
            return L("%@ failed (%d/%d)", verb, outcome.failed, total)
        }
        return L("%@ → %d ok, %d failed", verb, outcome.done, outcome.failed)
    }
}
