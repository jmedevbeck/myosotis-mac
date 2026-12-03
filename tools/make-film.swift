// Grave `tools/motion/myosotis.html` en .mp4.
//
// Pourquoi pas un enregistrement d'écran : parce qu'il dépend de la machine.
// La cadence vacille, le curseur du système passe dans le champ, la fenêtre
// n'a jamais exactement la bonne taille, et il faut être devant. Ici la page
// est chargée dans une WKWebView hors écran, on lui demande une image à
// l'instant t -- `window.__film.seek(t)`, qui ne lit aucune horloge -- et on
// pousse la capture dans un AVAssetWriter. Deux gravures donnent le même
// fichier, à l'octet près.
//
// Pourquoi pas ffmpeg : il n'est pas installé, et il n'a pas à l'être. H.264
// est dans AVFoundation, que l'app utilise déjà pour convertir.
//
//   swift tools/make-film.swift [sortie.mp4] [images/s] [largeur] [hauteur] [bits/s]
//
// Par défaut : dist/Myosotis-<version>.mp4, 60 images/s, 1920 x 1080, 12 Mb/s.
// Le débit se descend pour un forum qui plafonne les pièces jointes : du grain
// sur des aplats, c'est ce qui coûte le plus cher à compresser, et c'est lui
// qui fait la taille du fichier bien plus que la définition.

import AppKit
import AVFoundation
import WebKit

// ---------------------------------------------------------------------------
// Les arguments

let args = Array(CommandLine.arguments.dropFirst())
let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()

let page = root.appendingPathComponent("tools/motion/myosotis.html")
guard FileManager.default.fileExists(atPath: page.path) else {
    FileHandle.standardError.write("!! introuvable : \(page.path)\n".data(using: .utf8)!)
    exit(1)
}

let version: String = {
    let plist = root.appendingPathComponent("Resources/Info.plist")
    guard let data = try? Data(contentsOf: plist),
          let any = try? PropertyListSerialization.propertyList(from: data, format: nil),
          let dict = any as? [String: Any],
          let v = dict["CFBundleShortVersionString"] as? String else { return "0" }
    return v
}()

let output = URL(fileURLWithPath: args.count > 0 ? args[0]
    : root.appendingPathComponent("dist/Myosotis-\(version).mp4").path)
let fps = Int32(args.count > 1 ? (Int32(args[1]) ?? 60) : 60)
let width = args.count > 2 ? (Int(args[2]) ?? 1920) : 1920
let height = args.count > 3 ? (Int(args[3]) ?? 1080) : 1080
let bitrate = args.count > 4 ? (Int(args[4]) ?? 12_000_000) : 12_000_000

// Pas d'icône dans le Dock, pas de vol de focus : l'outil doit pouvoir
// tourner pendant qu'on fait autre chose.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

func say(_ s: String) {
    FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!)
}

// ---------------------------------------------------------------------------
// La fenêtre hors écran. Une WKWebView sans fenêtre ne met rien en page ;
// celle-ci est posée très loin de tout écran, donc invisible, et compose
// quand même.

let frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
let window = NSWindow(contentRect: frame, styleMask: [.borderless],
                      backing: .buffered, defer: false)
window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
window.isReleasedWhenClosed = false

let configuration = WKWebViewConfiguration()
configuration.userContentController.addUserScript(
    WKUserScript(source: "window.__myosotisFilm = true;",
                 injectionTime: .atDocumentStart, forMainFrameOnly: true))
let web = WKWebView(frame: frame, configuration: configuration)
web.setValue(false, forKey: "drawsBackground")
window.contentView = web
window.orderFrontRegardless()

// ---------------------------------------------------------------------------
// Le graveur

final class Writer {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let width: Int, height: Int, fps: Int32

    init(to url: URL, width: Int, height: Int, fps: Int32, bitrate: Int) throws {
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Le `moov` en tête, pas en queue.
        //
        // Par défaut AVAssetWriter l'écrit à la fin, parce qu'il ne connaît
        // la table des images qu'une fois la dernière écrite. Un lecteur web
        // doit alors télécharger tout le fichier avant la première image, et
        // la plupart des forums renoncent : ils affichent une pièce jointe au
        // lieu d'un lecteur. Ce drapeau fait une seconde passe et remonte la
        // table devant les données.
        writer.shouldOptimizeForNetworkUse = true
        self.width = width; self.height = height; self.fps = fps

        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoMaxKeyFrameIntervalKey: Int(fps) * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: true
            ]
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ])
        guard writer.canAdd(input) else {
            throw NSError(domain: "film", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "piste vidéo refusée"])
        }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
    }

    /// Une NSImage redessinée dans un tampon à la taille exacte : la capture
    /// peut arriver en 2x selon l'écran, le film doit rester en 1920.
    func append(_ image: NSImage, at index: Int) -> Bool {
        while !input.isReadyForMoreMediaData {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
        guard let pool = adaptor.pixelBufferPool else { return false }
        var maybe: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &maybe) == kCVReturnSuccess,
              let buffer = maybe else { return false }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                      | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(rect)
        var proposed = rect
        if let cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
            context.interpolationQuality = .high
            context.draw(cg, in: rect)
        }
        return adaptor.append(buffer,
                              withPresentationTime: CMTime(value: Int64(index),
                                                           timescale: fps))
    }

    func finish(_ then: @escaping () -> Void) {
        input.markAsFinished()
        writer.finishWriting(completionHandler: then)
    }
}

// ---------------------------------------------------------------------------
// Le passage

var done = false
var failure: String?
var total = 0.0
var frames = 0
var index = 0
var film: Writer?

func fail(_ s: String) { failure = s; done = true }

func grab() {
    guard let film else { return fail("graveur absent") }
    if index >= frames {
        film.finish { done = true }
        return
    }
    let at = Double(index) / Double(fps)
    web.evaluateJavaScript("window.__film.seek(\(at))") { _, error in
        if let error { return fail("seek : \(error.localizedDescription)") }
        let shot = WKSnapshotConfiguration()
        shot.snapshotWidth = NSNumber(value: width)
        web.takeSnapshot(with: shot) { image, error in
            if let error { return fail("capture : \(error.localizedDescription)") }
            guard let image else { return fail("capture vide") }
            guard film.append(image, at: index) else {
                return fail("image \(index) refusée par l'encodeur")
            }
            index += 1
            if index % (Int(fps) * 2) == 0 {
                say(String(format: "    %4d / %d images (%.1f s)",
                           index, frames, at))
            }
            grab()
        }
    }
}

final class Loader: NSObject, WKNavigationDelegate {
    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
        // La page vient d'être mise en page ; c'est maintenant qu'elle sait
        // combien de temps dure la boucle.
        web.evaluateJavaScript("window.__film.total") { value, error in
            if let error { return fail("la page n'expose pas __film : \(error.localizedDescription)") }
            guard let seconds = value as? Double, seconds > 0 else {
                return fail("durée illisible")
            }
            total = seconds
            frames = Int((seconds * Double(fps)).rounded())
            say("==> \(width) x \(height), \(fps) images/s, \(bitrate / 1_000_000) Mb/s, "
                + String(format: "%.1f s", seconds) + " — \(frames) images")
            do { film = try Writer(to: output, width: width, height: height,
                                   fps: fps, bitrate: bitrate) }
            catch { return fail(error.localizedDescription) }
            grab()
        }
    }

    func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail("chargement : \(error.localizedDescription)")
    }
    func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        fail("chargement : \(error.localizedDescription)")
    }
}

let loader = Loader()
web.navigationDelegate = loader
say("==> \(page.lastPathComponent)")
web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())

let deadline = Date(timeIntervalSinceNow: 900)
while !done && Date() < deadline {
    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
}

if let failure {
    FileHandle.standardError.write("!! \(failure)\n".data(using: .utf8)!)
    exit(1)
}
if !done {
    FileHandle.standardError.write("!! délai dépassé\n".data(using: .utf8)!)
    exit(1)
}
if let error = film?.writer.error {
    FileHandle.standardError.write("!! écriture : \(error.localizedDescription)\n".data(using: .utf8)!)
    exit(1)
}

let attributes = try? FileManager.default.attributesOfItem(atPath: output.path)
let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
say("==> \(output.path)")
say("    \(index) images, " + String(format: "%.1f s", total)
    + ", " + String(format: "%.1f Mo", Double(size) / 1_048_576))
exit(0)
