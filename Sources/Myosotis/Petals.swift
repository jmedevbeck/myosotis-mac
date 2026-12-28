import Foundation
import AVFoundation

/// What a petal does when the mouse is released on it.
enum PetalAction {
    /// Re-encode an image with ImageIO. `maxWidth == nil` keeps the original size.
    case image(type: ImageType, quality: Double, maxWidth: Int?, stripMetadata: Bool)
    /// Re-encode through an AVAssetExportSession preset (VideoToolbox under the hood).
    case avPreset(name: String, container: Container)
    /// H.264 held under a byte budget by AVAssetExportSession's own file length limit.
    case avSizeLimited(megabytes: Int)
    /// Remux the video track alone.
    case avStripAudio
    /// The audio track alone, as M4A.
    case avAudioOnly
    /// A single PNG pulled a third of the way in.
    case avStillFrame
    /// Rewrite audio with CoreAudio (no external dependency).
    case audioNative(format: AudioOut, bitrate: Int)
    /// Assemble a frame sequence into a movie.
    case sequenceMovie(codec: AVVideoCodecType, fps: Int, maxWidth: Int?)
    /// Rewrite every frame of a sequence as a still.
    case sequenceStills(type: ImageType, deep: Bool)
    /// Frame one of the shot, as a 16-bit PNG.
    case sequenceFirstFrame
    case sequenceContactSheet
    /// Report length and gaps without writing anything.
    case sequenceReport
    /// A whole sequence handed to ffmpeg as a printf pattern.
    case sequenceFFmpeg(ext: String, args: [String], fps: Int)
    /// Anything the system frameworks cannot write, one file at a time.
    case ffmpeg(ext: String, args: [String])
    /// The whole selection gathered into one PDF, one page per image.
    case pdfFromImages(paper: Paper)
    /// A text document laid out as PDF by AppKit's text system.
    case pdfFromDocument(paper: Paper)
    /// A web page rendered by WebKit, then written as PDF. `paper == nil` is
    /// one tall page the shape of the content; a named paper is paginated.
    case webPDF(paper: Paper?)
    /// A web page rendered by WebKit at a given viewport width, captured whole.
    case webImage(type: ImageType, width: Int)
    /// An SVG rasterised by WebKit.
    ///
    /// `width` in pixels when the size is the point -- an icon slot, a sprite
    /// sheet. `nil` instead multiplies the drawing's own size by `scale`, which
    /// is what you want when the SVG was drawn at the size it means.
    case svgRaster(type: ImageType, width: Int?, scale: Double)
    /// A text document rewritten as another text format.
    case documentText(format: TextOut)
    /// Pages of a PDF as stills.
    case pdfPages(type: ImageType, dpi: Int, onlyFirst: Bool)
    /// Rasterise and re-wrap, which is what actually shrinks a PDF full of scans.
    case pdfCompress(dpi: Int, quality: Double)
    /// Re-encodes only the pictures inside the PDF; text and drawings stay
    /// as they are, selectable and sharp.
    case pdfLighten(dpi: Int, quality: Double)
    /// Several PDFs into one.
    case pdfMerge
    /// The text layer of a PDF, as a .txt.
    case pdfTextLayer
    /// Every standard icon size in one .icns or .ico.
    case iconSet(ico: Bool)
    /// Frames into an animated GIF, written by ImageIO — no ffmpeg.
    case animatedGIF(fps: Int, width: Int)
    /// Speech to text, on the machine. `locale` nil means the system's.
    case transcribe(srt: Bool, locale: String?)
    /// Text to speech, on the machine. `locale` nil means the text's own
    /// language, detected.
    case speak(locale: String?)
    /// CSV, TSV or JSON rewritten in another of the three.
    case data(DataJobs.Format)
    /// The file as a `data:` URI, on the clipboard.
    case dataURI(DataJobs.URIStyle)
    /// Unpack an archive next to itself.
    case extract
    /// Say what is inside an archive without unpacking it.
    case listArchive
    case copyPath
    case copyFile
    case zip
    case reveal
    /// Hand the files to the system share sheet, on AirDrop.
    case airDrop
    /// Ask where, then move them there.
    case moveTo
    /// Open Terminal.app on the containing folder.
    case terminal
    /// Park the files on the shelf, to be dragged out later.
    case shelve
}

extension PetalAction {
    /// Whether this petal turns the source into the same thing in another form,
    /// and so could reasonably leave the source behind. A petal that only reads
    /// it, copies a path, or pulls one frame out of it never qualifies, whatever
    /// the originals policy says -- you still want the video after grabbing a
    /// still from it.
    var replacesSource: Bool {
        switch self {
        case .copyPath, .copyFile, .reveal,
             .sequenceReport, .sequenceContactSheet, .sequenceFirstFrame,
             // A capture of a page is a capture, not a replacement: you keep
             // the page, exactly as you keep the video after a still.
             .webImage,
             .avStillFrame, .pdfTextLayer, .listArchive, .iconSet,
             // "Move" has already dealt with the source -- that is the whole
             // action. Running the originals policy on top would be absurd.
             .airDrop, .moveTo, .terminal, .shelve,
             // You keep the recording. A transcript is not a replacement for it.
             .transcribe,
             // Nor is a recording of it a replacement for the text.
             .speak,
             // The clipboard holds a copy; the file is still the source.
             .dataURI:
            return false
        case let .pdfPages(_, _, onlyFirst):
            return !onlyFirst
        default:
            return true
        }
    }
}

enum ImageType {
    case jpeg, png, tiff, heic, avif, psd

    var ext: String {
        switch self {
        case .jpeg: return "jpg"
        case .png:  return "png"
        case .tiff: return "tif"
        case .heic: return "heic"
        case .avif: return "avif"
        case .psd:  return "psd"
        }
    }

    var identifier: String {
        switch self {
        case .jpeg: return "public.jpeg"
        case .png:  return "public.png"
        case .tiff: return "public.tiff"
        case .heic: return "public.heic"
        case .avif: return "public.avif"
        case .psd:  return "com.adobe.photoshop-image"
        }
    }
}

/// Target container for an AVFoundation export.
enum Container {
    case mp4, mov, m4a

    var fileType: AVFileType {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        case .m4a: return .m4a
        }
    }

    static func ext(for fileType: AVFileType) -> String {
        switch fileType {
        case .mp4: return "mp4"
        case .mov: return "mov"
        case .m4a: return "m4a"
        case .m4v: return "m4v"
        default:   return "mov"
        }
    }
}

enum AudioOut {
    case wav, aiff, m4a

    var ext: String {
        switch self {
        case .wav:  return "wav"
        case .aiff: return "aiff"
        case .m4a:  return "m4a"
        }
    }
}

/// One choice in the ring that opens when the cursor dwells on a petal.
struct PetalOption {
    let label: String
    let action: PetalAction
    /// A second, smaller line that says what the label means, when the label
    /// alone is jargon ("A5", "Letter"). The option tiles are too narrow for
    /// the explanation to be the label itself.
    var sub: String? = nil

    init(label: String, action: PetalAction, sub: String? = nil) {
        self.label = label
        self.action = action
        self.sub = sub
    }

    /// A paper size, named short with its meaning underneath.
    init(paper: Paper, action: PetalAction) {
        self.init(label: paper.shortLabel, action: action, sub: paper.meaning)
    }
}

struct Petal {
    let label: String
    let sub: String?
    let action: PetalAction
    var options: [PetalOption] = []
    var enabled: Bool = true
}

enum Ring: Equatable {
    case convert   // Shift
    case tools     // Control
    case actions   // Option

    var title: String {
        switch self {
        case .convert: return L("Convert")
        case .tools:   return L("Tools")
        case .actions: return L("Actions")
        }
    }

    /// Stable across versions, unlike the title: it is written to disk.
    var id: String {
        switch self {
        case .convert: return "convert"
        case .tools:   return "tools"
        case .actions: return "actions"
        }
    }

    static func named(_ id: String) -> Ring? {
        switch id {
        case "convert": return .convert
        case "tools":   return .tools
        case "actions": return .actions
        default:        return nil
        }
    }

    // MARK: - Capability checks

    private static let presets: Set<String> = Set(AVAssetExportSession.allExportPresets())
    private static func hasPreset(_ name: String) -> Bool { presets.contains(name) }
    private static var hasFFmpeg: Bool { Converter.ffmpegPath != nil }

    /// ffmpeg is there *and* was built with this encoder. Homebrew's ffmpeg
    /// 9.1 has no libwebp: the WEBP petal was offered and always failed.
    private static func hasEncoder(_ name: String) -> Bool {
        Converter.ffmpegEncoders.contains(name)
    }

    // MARK: - Dispatch

    func petals(for kind: MediaKind) -> [Petal] {
        switch (self, kind) {
        // A folder with nothing readable in it, or a file of unknown kind: the
        // image petals used to stand here, and every one of them failed.
        case (.actions, _), (_, .other):
            return Self.actionPetals
        case (.convert, .image):
            return Self.imageConvert
        case (.tools, .image):
            return Self.imageTools
        case (.convert, .video):
            return Self.videoConvert
        case (.tools, .video):
            return Self.videoTools
        case (.convert, .audio):
            return Self.audioConvert
        case (.tools, .audio):
            return Self.audioTools
        case (.convert, .sequence):
            return Self.sequenceConvert
        case (.tools, .sequence):
            return Self.sequenceTools
        case (.convert, .document):
            return Self.documentConvert
        case (.tools, .document):
            return Self.documentTools
        case (.convert, .web):
            return Self.webConvert
        case (.tools, .web):
            return Self.webTools
        case (.convert, .vector):
            return Self.vectorConvert
        case (.tools, .vector):
            return Self.vectorTools
        case (.convert, .pdf):
            return Self.pdfConvert
        case (.tools, .pdf):
            return Self.pdfTools
        case (.convert, .raw):
            return Self.rawConvert
        // A raw file develops like any other image once ImageIO has read it,
        // so the tools ring is the same one.
        case (.tools, .raw):
            return Self.imageTools
        case (.convert, .archive), (.tools, .archive):
            return Self.archivePetals
        case (.convert, .data):
            return Self.dataConvert
        case (.tools, .data):
            return Self.dataTools
        }
    }

    // MARK: Images

    private static func jpg(_ quality: Double, width: Int? = nil) -> PetalAction {
        .image(type: .jpeg, quality: quality, maxWidth: width, stripMetadata: false)
    }

    private static let imageConvert: [Petal] = [
        Petal(label: "JPG", sub: "90 %",
              action: jpg(0.90),
              options: [PetalOption(label: "95 %", action: jpg(0.95)),
                        PetalOption(label: "75 %", action: jpg(0.75)),
                        PetalOption(label: "60 %", action: jpg(0.60))]),
        Petal(label: "PNG", sub: nil,
              action: .image(type: .png, quality: 1.0, maxWidth: nil, stripMetadata: false)),
        Petal(label: "HEIC", sub: "85 %",
              action: .image(type: .heic, quality: 0.85, maxWidth: nil, stripMetadata: false),
              options: [
                PetalOption(label: "95 %", action: .image(type: .heic, quality: 0.95,
                                                          maxWidth: nil, stripMetadata: false)),
                PetalOption(label: "70 %", action: .image(type: .heic, quality: 0.70,
                                                          maxWidth: nil, stripMetadata: false))],
              enabled: Converter.canWrite(.heic)),
        Petal(label: "AVIF", sub: "80 %",
              action: .image(type: .avif, quality: 0.80, maxWidth: nil, stripMetadata: false),
              options: [
                PetalOption(label: "90 %", action: .image(type: .avif, quality: 0.90,
                                                          maxWidth: nil, stripMetadata: false)),
                PetalOption(label: "65 %", action: .image(type: .avif, quality: 0.65,
                                                          maxWidth: nil, stripMetadata: false))],
              enabled: Converter.canWrite(.avif)),
        Petal(label: "TIFF", sub: nil,
              action: .image(type: .tiff, quality: 1.0, maxWidth: nil, stripMetadata: false),
              options: [
                PetalOption(label: "PSD", action: .image(type: .psd, quality: 1.0,
                                                         maxWidth: nil, stripMetadata: false))]),
        Petal(label: "PDF", sub: "A4",
              action: .pdfFromImages(paper: .a4),
              options: [PetalOption(paper: .letter, action: .pdfFromImages(paper: .letter)),
                        PetalOption(paper: .a5, action: .pdfFromImages(paper: .a5)),
                        PetalOption(paper: .fit, action: .pdfFromImages(paper: .fit))]),
        Petal(label: "WEBP", sub: "ffmpeg",
              action: .ffmpeg(ext: "webp", args: ["-q:v", "80"]),
              options: [
                PetalOption(label: "90 %", action: .ffmpeg(ext: "webp", args: ["-q:v", "90"])),
                PetalOption(label: "60 %", action: .ffmpeg(ext: "webp", args: ["-q:v", "60"]))],
              enabled: hasEncoder("libwebp")),
    ]

    private static let imageTools: [Petal] = [
        Petal(label: L("Compress"), sub: "JPG q 60",
              action: jpg(0.60),
              options: [PetalOption(label: "75 %", action: jpg(0.75)),
                        PetalOption(label: "45 %", action: jpg(0.45)),
                        PetalOption(label: "30 %", action: jpg(0.30))]),
        Petal(label: "2048 px", sub: L("width"),
              action: jpg(0.90, width: 2048),
              options: [PetalOption(label: "3840", action: jpg(0.90, width: 3840)),
                        PetalOption(label: "2560", action: jpg(0.90, width: 2560)),
                        PetalOption(label: "1600", action: jpg(0.90, width: 1600))]),
        Petal(label: "1080 px", sub: L("width"),
              action: jpg(0.90, width: 1080),
              options: [PetalOption(label: "1280", action: jpg(0.90, width: 1280)),
                        PetalOption(label: "720", action: jpg(0.90, width: 720)),
                        PetalOption(label: "540", action: jpg(0.90, width: 540))]),
        Petal(label: L("Clean"), sub: "EXIF / GPS",
              action: .image(type: .jpeg, quality: 0.95, maxWidth: nil, stripMetadata: true)),
        Petal(label: L("Icon"), sub: "ICNS",
              action: .iconSet(ico: false),
              options: [PetalOption(label: "ICO", action: .iconSet(ico: true))],
              enabled: IconJobs.canWrite(ico: false)),
        dataURIPetal,
    ]

    /// For whoever writes HTML or CSS: the picture inlined, ready to paste.
    private static let dataURIPetal =
        Petal(label: "Data URI", sub: L("copy"),
              action: .dataURI(.bare),
              options: [PetalOption(label: "CSS", action: .dataURI(.css), sub: "url()"),
                        PetalOption(label: "HTML", action: .dataURI(.img), sub: "<img>")])

    // MARK: Video

    private static let videoConvert: [Petal] = [
        Petal(label: "MP4", sub: "H.264",
              action: .avPreset(name: AVAssetExportPresetHighestQuality, container: .mp4),
              options: [
                PetalOption(label: "1080p", action: .avPreset(name: AVAssetExportPreset1920x1080,
                                                              container: .mp4)),
                PetalOption(label: "720p", action: .avPreset(name: AVAssetExportPreset1280x720,
                                                             container: .mp4)),
                PetalOption(label: "540p", action: .avPreset(name: AVAssetExportPreset960x540,
                                                             container: .mp4))],
              enabled: hasPreset(AVAssetExportPresetHighestQuality)),
        Petal(label: "HEVC", sub: "H.265",
              action: .avPreset(name: AVAssetExportPresetHEVCHighestQuality, container: .mp4),
              options: [
                PetalOption(label: "1080p", action: .avPreset(name: AVAssetExportPresetHEVC1920x1080,
                                                              container: .mp4)),
                PetalOption(label: "2160p", action: .avPreset(name: AVAssetExportPresetHEVC3840x2160,
                                                              container: .mp4))],
              enabled: hasPreset(AVAssetExportPresetHEVCHighestQuality)),
        Petal(label: "ProRes 422", sub: "LPCM",
              action: .avPreset(name: AVAssetExportPresetAppleProRes422LPCM, container: .mov),
              enabled: hasPreset(AVAssetExportPresetAppleProRes422LPCM)),
        Petal(label: "ProRes 4444", sub: "LPCM",
              action: .avPreset(name: AVAssetExportPresetAppleProRes4444LPCM, container: .mov),
              enabled: hasPreset(AVAssetExportPresetAppleProRes4444LPCM)),
        Petal(label: "AV1", sub: "ffmpeg",
              action: .ffmpeg(ext: "mp4", args: ["-c:v", "libsvtav1", "-crf", "32",
                                                 "-preset", "6", "-c:a", "aac", "-b:a", "128k"]),
              options: [
                PetalOption(label: "crf 24", action: .ffmpeg(ext: "mp4", args: [
                    "-c:v", "libsvtav1", "-crf", "24", "-preset", "6",
                    "-c:a", "aac", "-b:a", "160k"])),
                PetalOption(label: "crf 40", action: .ffmpeg(ext: "mp4", args: [
                    "-c:v", "libsvtav1", "-crf", "40", "-preset", "8",
                    "-c:a", "aac", "-b:a", "96k"]))],
              enabled: hasEncoder("libsvtav1")),
        Petal(label: "WEBM", sub: "ffmpeg",
              action: .ffmpeg(ext: "webm", args: ["-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0",
                                                  "-c:a", "libopus", "-b:a", "128k"]),
              enabled: hasEncoder("libvpx-vp9") && hasEncoder("libopus")),
    ]

    private static let videoTools: [Petal] = [
        Petal(label: "1080p", sub: "H.264",
              action: .avPreset(name: AVAssetExportPreset1920x1080, container: .mp4),
              options: [
                PetalOption(label: "720p", action: .avPreset(name: AVAssetExportPreset1280x720,
                                                             container: .mp4)),
                PetalOption(label: "540p", action: .avPreset(name: AVAssetExportPreset960x540,
                                                             container: .mp4)),
                PetalOption(label: "480p", action: .avPreset(name: AVAssetExportPreset640x480,
                                                             container: .mp4))],
              enabled: hasPreset(AVAssetExportPreset1920x1080)),
        Petal(label: L("< 25 MB"), sub: L("sharing"),
              action: .avSizeLimited(megabytes: 25),
              options: [PetalOption(label: L("10 MB"), action: .avSizeLimited(megabytes: 10)),
                        PetalOption(label: L("8 MB"), action: .avSizeLimited(megabytes: 8))],
              enabled: hasPreset(AVAssetExportPresetHighestQuality)),
        // Passthrough is a constant, not one of allExportPresets(), so it needs no gate.
        Petal(label: L("No audio"), sub: L("remux"),
              action: .avStripAudio),
        Petal(label: L("Still frame"), sub: "PNG",
              action: .avStillFrame),
        Petal(label: L("Audio only"), sub: "M4A",
              action: .avAudioOnly,
              enabled: hasPreset(AVAssetExportPresetAppleM4A)),
        // Written by ImageIO, so it needs nothing installed. ffmpeg builds a
        // better palette: when it is there, it writes all three. A third
        // option « palette ffmpeg » did not fit in its tile.
        Petal(label: "GIF", sub: "12 / 640",
              action: videoGIF(fps: 12, width: 640),
              options: [PetalOption(label: "15 / 480", action: videoGIF(fps: 15, width: 480)),
                        PetalOption(label: "10 / 320", action: videoGIF(fps: 10, width: 320))]),
    ] + transcriptionPetals

    private static func videoGIF(fps: Int, width: Int) -> PetalAction {
        hasFFmpeg ? gif(fps: fps, width: width) : .animatedGIF(fps: fps, width: width)
    }

    private static func gif(fps: Int, width: Int) -> PetalAction {
        .ffmpeg(ext: "gif", args: [
            "-vf", "fps=\(fps),scale=\(width):-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse",
            "-loop", "0"])
    }

    // MARK: Audio

    private static let audioConvert: [Petal] = [
        Petal(label: "MP3", sub: "ffmpeg",
              action: .ffmpeg(ext: "mp3", args: ["-c:a", "libmp3lame", "-q:a", "2"]),
              options: [
                PetalOption(label: "320k", action: .ffmpeg(ext: "mp3", args: [
                    "-c:a", "libmp3lame", "-b:a", "320k"])),
                PetalOption(label: "192k", action: .ffmpeg(ext: "mp3", args: [
                    "-c:a", "libmp3lame", "-b:a", "192k"])),
                PetalOption(label: "128k", action: .ffmpeg(ext: "mp3", args: [
                    "-c:a", "libmp3lame", "-b:a", "128k"]))],
              enabled: hasEncoder("libmp3lame")),
        Petal(label: "WAV", sub: L("PCM 24-bit"),
              action: .audioNative(format: .wav, bitrate: 0)),
        Petal(label: "AIFF", sub: L("PCM 24-bit"),
              action: .audioNative(format: .aiff, bitrate: 0)),
        Petal(label: "M4A", sub: "AAC 256k",
              action: .audioNative(format: .m4a, bitrate: 256_000),
              options: [
                PetalOption(label: "192k", action: .audioNative(format: .m4a, bitrate: 192_000)),
                PetalOption(label: "128k", action: .audioNative(format: .m4a, bitrate: 128_000))]),
        Petal(label: "FLAC", sub: "ffmpeg",
              action: .ffmpeg(ext: "flac", args: ["-c:a", "flac"]),
              enabled: hasFFmpeg),
        Petal(label: "OPUS", sub: "ffmpeg",
              action: .ffmpeg(ext: "opus", args: ["-c:a", "libopus", "-b:a", "128k"]),
              options: [
                PetalOption(label: "192k", action: .ffmpeg(ext: "opus", args: [
                    "-c:a", "libopus", "-b:a", "192k"])),
                PetalOption(label: "96k", action: .ffmpeg(ext: "opus", args: [
                    "-c:a", "libopus", "-b:a", "96k"]))],
              enabled: hasEncoder("libopus")),
    ]

    /// Two petals, same pair everywhere audio can be found. The default
    /// language is the system's; the options are there for a file that is not
    /// in it.
    private static var transcriptionPetals: [Petal] {
        let available = SpeechJobs.canTranscribe()
        return [
            Petal(label: L("Text"), sub: L("transcribe"),
                  action: .transcribe(srt: false, locale: nil),
                  options: [
                    PetalOption(label: "français",
                                action: .transcribe(srt: false, locale: "fr-FR")),
                    PetalOption(label: "english",
                                action: .transcribe(srt: false, locale: "en-US"))],
                  enabled: available),
            Petal(label: L("Subtitles"), sub: "SRT",
                  action: .transcribe(srt: true, locale: nil),
                  options: [
                    PetalOption(label: "français",
                                action: .transcribe(srt: true, locale: "fr-FR")),
                    PetalOption(label: "english",
                                action: .transcribe(srt: true, locale: "en-US"))],
                  enabled: available),
        ]
    }

    private static let audioTools: [Petal] = transcriptionPetals + [
        Petal(label: "-14 LUFS", sub: "ffmpeg",
              action: .ffmpeg(ext: "wav", args: ["-af", "loudnorm=I=-14:TP=-1:LRA=11"]),
              options: [
                PetalOption(label: "-16", action: .ffmpeg(ext: "wav", args: [
                    "-af", "loudnorm=I=-16:TP=-1:LRA=11"])),
                PetalOption(label: "-23", action: .ffmpeg(ext: "wav", args: [
                    "-af", "loudnorm=I=-23:TP=-1:LRA=11"]))],
              enabled: hasFFmpeg),
        Petal(label: "Mono", sub: "ffmpeg",
              action: .ffmpeg(ext: "wav", args: ["-ac", "1"]),
              enabled: hasFFmpeg),
        Petal(label: L("Fades"), sub: L("0.3 s"),
              action: fades(0.3),
              options: [PetalOption(label: L("1 s"), action: fades(1.0)),
                        PetalOption(label: L("2 s"), action: fades(2.0))],
              enabled: hasFFmpeg),
        Petal(label: "Denoise", sub: "ffmpeg",
              action: .ffmpeg(ext: "wav", args: ["-af", "afftdn=nr=12"]),
              options: [PetalOption(label: L("light"), action: .ffmpeg(ext: "wav", args: [
                            "-af", "afftdn=nr=6"])),
                        PetalOption(label: L("strong"), action: .ffmpeg(ext: "wav", args: [
                            "-af", "afftdn=nr=24"]))],
              enabled: hasFFmpeg),
    ]

    private static func fades(_ seconds: Double) -> PetalAction {
        .ffmpeg(ext: "wav", args: [
            "-af", "afade=t=in:d=\(seconds),areverse,afade=t=in:d=\(seconds),areverse"])
    }

    // MARK: Sequences

    private static let sequenceConvert: [Petal] = [
        Petal(label: "MP4", sub: "Rec.709",
              action: .sequenceMovie(codec: .h264, fps: 24, maxWidth: nil),
              options: [
                PetalOption(label: L("25 fps"), action: .sequenceMovie(codec: .h264, fps: 25,
                                                                    maxWidth: nil)),
                PetalOption(label: L("30 fps"), action: .sequenceMovie(codec: .h264, fps: 30,
                                                                    maxWidth: nil)),
                PetalOption(label: L("48 fps"), action: .sequenceMovie(codec: .h264, fps: 48,
                                                                    maxWidth: nil))]),
        Petal(label: "ProRes 4444", sub: L("24 fps"),
              action: .sequenceMovie(codec: .proRes4444, fps: 24, maxWidth: nil),
              options: [
                PetalOption(label: L("25 fps"), action: .sequenceMovie(codec: .proRes4444, fps: 25,
                                                                    maxWidth: nil)),
                PetalOption(label: L("30 fps"), action: .sequenceMovie(codec: .proRes4444, fps: 30,
                                                                    maxWidth: nil))]),
        Petal(label: "ProRes 422", sub: "HQ",
              action: .sequenceMovie(codec: .proRes422HQ, fps: 24, maxWidth: nil),
              options: [
                PetalOption(label: "422", action: .sequenceMovie(codec: .proRes422, fps: 24,
                                                                 maxWidth: nil)),
                PetalOption(label: "LT", action: .sequenceMovie(codec: .proRes422LT, fps: 24,
                                                                maxWidth: nil))]),
        Petal(label: "PNG 16", sub: L("per frame"),
              action: .sequenceStills(type: .png, deep: true),
              options: [
                PetalOption(label: "PNG 8", action: .sequenceStills(type: .png, deep: false)),
                PetalOption(label: "JPG", action: .sequenceStills(type: .jpeg, deep: false))]),
        Petal(label: "TIFF 16", sub: L("per frame"),
              action: .sequenceStills(type: .tiff, deep: true)),
        Petal(label: "DNxHR", sub: "ffmpeg",
              action: .sequenceFFmpeg(ext: "mov", args: [
                "-c:v", "dnxhd", "-profile:v", "dnxhr_hq", "-pix_fmt", "yuv422p"], fps: 24),
              options: [
                PetalOption(label: "SQ", action: .sequenceFFmpeg(ext: "mov", args: [
                    "-c:v", "dnxhd", "-profile:v", "dnxhr_sq", "-pix_fmt", "yuv422p"], fps: 24)),
                PetalOption(label: "444", action: .sequenceFFmpeg(ext: "mov", args: [
                    "-c:v", "dnxhd", "-profile:v", "dnxhr_444", "-pix_fmt", "yuv444p10le"],
                    fps: 24))],
              enabled: hasFFmpeg),
    ]

    private static let sequenceTools: [Petal] = [
        Petal(label: L("Gaps"), sub: L("check"),
              action: .sequenceReport),
        Petal(label: L("Sheet"), sub: L("contact"),
              action: .sequenceContactSheet),
        Petal(label: "MP4 1080p", sub: L("review"),
              action: .sequenceMovie(codec: .h264, fps: 24, maxWidth: 1920),
              options: [
                PetalOption(label: "1280", action: .sequenceMovie(codec: .h264, fps: 24,
                                                                  maxWidth: 1280)),
                PetalOption(label: "3840", action: .sequenceMovie(codec: .h264, fps: 24,
                                                                  maxWidth: 3840))]),
        Petal(label: L("1st frame"), sub: "PNG 16",
              action: .sequenceFirstFrame),
        Petal(label: "GIF", sub: "12 / 640",
              action: .animatedGIF(fps: 12, width: 640),
              options: [PetalOption(label: "15 / 480", action: .animatedGIF(fps: 15, width: 480)),
                        PetalOption(label: "10 / 320", action: .animatedGIF(fps: 10, width: 320))]),
    ]

    // MARK: Documents

    private static let documentConvert: [Petal] = [
        Petal(label: "PDF", sub: "A4",
              action: .pdfFromDocument(paper: .a4),
              options: [PetalOption(paper: .letter, action: .pdfFromDocument(paper: .letter)),
                        PetalOption(paper: .a5, action: .pdfFromDocument(paper: .a5))]),
        Petal(label: "DOCX", sub: "Word",
              action: .documentText(format: .docx),
              enabled: PDFJobs.canWrite(.docx)),
        Petal(label: "RTF", sub: nil,
              action: .documentText(format: .rtf),
              enabled: PDFJobs.canWrite(.rtf)),
        Petal(label: "HTML", sub: nil,
              action: .documentText(format: .html),
              enabled: PDFJobs.canWrite(.html)),
        Petal(label: "TXT", sub: L("plain text"),
              action: .documentText(format: .txt)),
    ]

    // MARK: Vector drawings

    /// Deliberately the image ring's own formats, in the image ring's own
    /// order. Someone dragging an SVG is dragging a picture and expects to see
    /// PNG and JPG, not a vocabulary they have to learn. What is behind the
    /// petals is different -- WebKit draws it, ImageIO only writes it down --
    /// and that is nobody's business but this file's.
    private static let vectorConvert: [Petal] = [
        Petal(label: "PNG", sub: "2×",
              action: .svgRaster(type: .png, width: nil, scale: 2),
              options: [
                PetalOption(label: "1024 px",
                            action: .svgRaster(type: .png, width: 1_024, scale: 1)),
                PetalOption(label: "2048 px",
                            action: .svgRaster(type: .png, width: 2_048, scale: 1)),
                PetalOption(label: "512 px",
                            action: .svgRaster(type: .png, width: 512, scale: 1))]),
        Petal(label: "JPG", sub: "2×",
              action: .svgRaster(type: .jpeg, width: nil, scale: 2),
              options: [
                PetalOption(label: "1024 px",
                            action: .svgRaster(type: .jpeg, width: 1_024, scale: 1)),
                PetalOption(label: "2048 px",
                            action: .svgRaster(type: .jpeg, width: 2_048, scale: 1))]),
        Petal(label: "HEIC", sub: "2×",
              action: .svgRaster(type: .heic, width: nil, scale: 2),
              enabled: Converter.canWrite(.heic)),
        Petal(label: "TIFF", sub: "2×",
              action: .svgRaster(type: .tiff, width: nil, scale: 2)),
        // Par WebKit aussi, et le dessin y reste vectoriel : un PDF qui ne
        // pixellise pas quand on zoome.
        Petal(label: "PDF", sub: L("still vector"),
              action: .webPDF(paper: nil)),
    ]

    /// The sizes an icon is actually asked for.
    private static let vectorTools: [Petal] = [
        Petal(label: L("Icon size"), sub: "1024 px",
              action: .svgRaster(type: .png, width: 1_024, scale: 1),
              options: [
                PetalOption(label: "512 px",
                            action: .svgRaster(type: .png, width: 512, scale: 1)),
                PetalOption(label: "256 px",
                            action: .svgRaster(type: .png, width: 256, scale: 1)),
                PetalOption(label: "128 px",
                            action: .svgRaster(type: .png, width: 128, scale: 1))]),
        Petal(label: "Retina", sub: "3×",   // nom propre : rien à traduire
              action: .svgRaster(type: .png, width: nil, scale: 3)),
        Petal(label: L("Native size"), sub: "1×",
              action: .svgRaster(type: .png, width: nil, scale: 1)),
        dataURIPetal,
    ]

    // MARK: Web pages

    /// What a page can become. The first two go through WebKit and give what a
    /// browser shows; the last three go through AppKit's text system and give
    /// what the page *says*. Both are wanted, for different reasons, and the
    /// ring is the only place that says which is which.
    private static let webConvert: [Petal] = [
        Petal(label: "PDF", sub: "A4",
              action: .webPDF(paper: .a4),
              options: [PetalOption(paper: .letter, action: .webPDF(paper: .letter)),
                        PetalOption(paper: .a5, action: .webPDF(paper: .a5)),
                        // One tall page the shape of the content: a record of
                        // the page as it looks, not a document for paper.
                        PetalOption(label: L("Full page"), action: .webPDF(paper: nil))]),
        Petal(label: "PNG", sub: L("full page"),
              action: .webImage(type: .png, width: 1_440),
              options: [PetalOption(label: "JPG", action: .webImage(type: .jpeg, width: 1_440))]),
        Petal(label: "TXT", sub: L("plain text"),
              action: .documentText(format: .txt)),
        Petal(label: "DOCX", sub: "Word",
              action: .documentText(format: .docx),
              enabled: PDFJobs.canWrite(.docx)),
        Petal(label: "RTF", sub: nil,
              action: .documentText(format: .rtf),
              enabled: PDFJobs.canWrite(.rtf)),
    ]

    /// A page is not one picture: it is a different picture at every width.
    /// These three are the widths a person actually checks.
    private static let webTools: [Petal] = [
        Petal(label: L("Desktop"), sub: "1440 px",
              action: .webImage(type: .png, width: 1_440),
              options: [PetalOption(label: "1920 px", action: .webImage(type: .png, width: 1_920))]),
        Petal(label: L("Tablet"), sub: "820 px",
              action: .webImage(type: .png, width: 820)),
        Petal(label: L("Mobile"), sub: "390 px",
              action: .webImage(type: .png, width: 390)),
        Petal(label: L("Full page"), sub: "PDF",
              action: .webPDF(paper: nil)),
        Petal(label: L("Read the text"), sub: "TXT",
              action: .documentText(format: .txt)),
    ]

    private static let documentTools: [Petal] = [
        Petal(label: "PDF A4", sub: "portrait",
              action: .pdfFromDocument(paper: .a4)),
        Petal(label: "PDF Letter", sub: "US",
              action: .pdfFromDocument(paper: .letter)),
        Petal(label: "PDF A5", sub: L("compact"),
              action: .pdfFromDocument(paper: .a5)),
        Petal(label: "TXT", sub: L("plain text"),
              action: .documentText(format: .txt)),
        readAloudPetal,
    ]

    /// Same pair of languages as the transcription petals, the other way
    /// round. The default is the language the text is written in.
    private static var readAloudPetal: Petal {
        Petal(label: L("Read aloud"), sub: "M4A",
              action: .speak(locale: nil),
              options: [PetalOption(label: "français", action: .speak(locale: "fr-FR")),
                        PetalOption(label: "english", action: .speak(locale: "en-US"))],
              enabled: !AVSpeechSynthesisVoice.speechVoices().isEmpty)
    }

    // MARK: PDF

    private static let pdfConvert: [Petal] = [
        Petal(label: "JPG", sub: "150 dpi",
              action: .pdfPages(type: .jpeg, dpi: 150, onlyFirst: false),
              options: [
                PetalOption(label: "300 dpi",
                            action: .pdfPages(type: .jpeg, dpi: 300, onlyFirst: false)),
                PetalOption(label: "72 dpi",
                            action: .pdfPages(type: .jpeg, dpi: 72, onlyFirst: false))]),
        Petal(label: "PNG", sub: "150 dpi",
              action: .pdfPages(type: .png, dpi: 150, onlyFirst: false),
              options: [
                PetalOption(label: "300 dpi",
                            action: .pdfPages(type: .png, dpi: 300, onlyFirst: false)),
                PetalOption(label: "72 dpi",
                            action: .pdfPages(type: .png, dpi: 72, onlyFirst: false))]),
        Petal(label: "TIFF", sub: "300 dpi",
              action: .pdfPages(type: .tiff, dpi: 300, onlyFirst: false)),
        Petal(label: "TXT", sub: L("text layer"),
              action: .pdfTextLayer),
    ]

    private static let pdfTools: [Petal] = [
        Petal(label: L("Lighten"), sub: L("text kept"),
              action: .pdfLighten(dpi: 150, quality: 0.7),
              options: [PetalOption(label: "200 dpi", action: .pdfLighten(dpi: 200, quality: 0.85)),
                        PetalOption(label: "100 dpi", action: .pdfLighten(dpi: 100, quality: 0.55))]),
        Petal(label: L("Compress"), sub: L("scans · 150 dpi"),
              action: .pdfCompress(dpi: 150, quality: 0.6),
              options: [PetalOption(label: "200 dpi", action: .pdfCompress(dpi: 200,
                                                                           quality: 0.7)),
                        PetalOption(label: "100 dpi", action: .pdfCompress(dpi: 100,
                                                                           quality: 0.5)),
                        PetalOption(label: "72 dpi", action: .pdfCompress(dpi: 72,
                                                                          quality: 0.45))]),
        Petal(label: L("Merge"), sub: L("into one PDF"),
              action: .pdfMerge),
        Petal(label: L("1st page"), sub: "PNG 150",
              action: .pdfPages(type: .png, dpi: 150, onlyFirst: true),
              options: [
                PetalOption(label: "JPG",
                            action: .pdfPages(type: .jpeg, dpi: 150, onlyFirst: true)),
                PetalOption(label: "300 dpi",
                            action: .pdfPages(type: .png, dpi: 300, onlyFirst: true))]),
        Petal(label: "TXT", sub: L("text layer"),
              action: .pdfTextLayer),
        readAloudPetal,
    ]

    // MARK: Data

    /// The same three formats in both rings: a CSV can become JSON, but also
    /// a CSV Excel opens, and a JSON can be re-indented as well as tabled.
    private static let dataConvert: [Petal] = [
        Petal(label: "JSON", sub: L("indented"),
              action: .data(.json(indent: true)),
              options: [PetalOption(label: L("compact"), action: .data(.json(indent: false)),
                                    sub: L("one line"))]),
        Petal(label: "CSV", sub: L("commas"),
              action: .data(.csv(separator: ",", excel: false)),
              options: [PetalOption(label: "Excel", action: .data(.csv(separator: ";", excel: true)),
                                    sub: L("semicolons"))]),
        Petal(label: "TSV", sub: L("tabs"),
              action: .data(.csv(separator: "\t", excel: false))),
    ]

    private static let dataTools: [Petal] = dataConvert

    // MARK: Raw

    // Every petal here goes through the same ImageIO path as a JPEG or a PNG:
    // macOS develops the raw file, we re-encode what it hands back. Quality is
    // set a notch higher than for images, because a raw file is the negative --
    // this is the only encode it will get.
    private static let rawConvert: [Petal] = [
        Petal(label: "JPG", sub: "95 %",
              action: jpg(0.95),
              options: [PetalOption(label: "90 %", action: jpg(0.90)),
                        PetalOption(label: "80 %", action: jpg(0.80))]),
        Petal(label: "HEIC", sub: "90 %",
              action: .image(type: .heic, quality: 0.90, maxWidth: nil, stripMetadata: false),
              options: [
                PetalOption(label: "95 %", action: .image(type: .heic, quality: 0.95,
                                                          maxWidth: nil, stripMetadata: false))],
              enabled: Converter.canWrite(.heic)),
        Petal(label: "PNG", sub: nil,
              action: .image(type: .png, quality: 1.0, maxWidth: nil, stripMetadata: false)),
        Petal(label: "TIFF", sub: nil,
              action: .image(type: .tiff, quality: 1.0, maxWidth: nil, stripMetadata: false)),
        Petal(label: "2048 px", sub: "JPG q 95",
              action: jpg(0.95, width: 2048),
              options: [PetalOption(label: "3840", action: jpg(0.95, width: 3840)),
                        PetalOption(label: "1600", action: jpg(0.95, width: 1600))]),
        Petal(label: L("Clean"), sub: "EXIF / GPS",
              action: .image(type: .jpeg, quality: 0.95, maxWidth: nil, stripMetadata: true)),
    ]

    // MARK: Archives

    // Unpacking and looking inside are the only two things worth doing to an
    // archive, so both rings show the same pair.
    private static let archivePetals: [Petal] = [
        Petal(label: L("Extract"), sub: L("alongside"),
              action: .extract),
        Petal(label: L("List"), sub: L("without opening"),
              action: .listArchive),
    ]

    // MARK: Actions

    private static let actionPetals: [Petal] = [
        Petal(label: L("Path"), sub: L("copy"), action: .copyPath),
        Petal(label: L("File"), sub: L("copy"), action: .copyFile),
        Petal(label: "ZIP", sub: nil, action: .zip),
        Petal(label: "AirDrop", sub: L("send"), action: .airDrop,
              enabled: FileActions.canAirDrop),
        Petal(label: L("Move"), sub: L("to…"), action: .moveTo),
        Petal(label: L("Shelf"), sub: L("keep"), action: .shelve),
        Petal(label: "Terminal", sub: L("here"), action: .terminal,
              enabled: FileActions.canOpenTerminal),
        Petal(label: "Finder", sub: L("reveal"), action: .reveal),
    ]
}
