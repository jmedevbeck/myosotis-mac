import AppKit
import ImageIO
import WebKit

/// Web pages rendered by the engine that actually renders web pages.
///
/// Myosotis already read HTML, through AppKit's text system, and that reader is
/// better than its reputation -- it honours fonts, sizes and colours. What it
/// cannot do is *lay out*: a CSS grid comes back as its cells one after the
/// other, flexbox is flattened, and no script runs. For a page written to be
/// looked at, the result is the text, not the page.
///
/// So the page is loaded into a WKWebView instead, off screen, and what comes
/// out is what a browser would show. The same trick as `tools/make-film.swift`,
/// which films the motion design: a window pushed far outside every screen
/// composes normally and is never seen.
///
/// **Nothing is downloaded.** A content rule list blocks every scheme but
/// `file:` and `data:`, so converting a page cannot make it phone anywhere --
/// not to a font host, not to an analytics endpoint, not to a tracking pixel.
/// A page that wants a remote font renders with a fallback, which is the right
/// trade for a converter that is used on files people did not write.
@MainActor
enum WebJobs {

    /// Extensions that make a drag a *page* rather than a document. `.md` and
    /// the Word family stay with the text system: they have no layout to
    /// preserve, and AppKit reads them better than WebKit would.
    /// `nonisolated`, because `MediaKind.of` has to ask this question while
    /// routing a drag, and routing does not happen on the main actor.
    nonisolated static let extensions: Set<String> = ["html", "htm", "xhtml", "webarchive"]

    /// Vector images. ImageIO cannot read SVG -- not a gap in this app, a gap
    /// in the framework -- and the README has listed it as missing since the
    /// first version. WebKit has rendered SVG for twenty years, and it is
    /// already here.
    nonisolated static let vectorExtensions: Set<String> = ["svg", "svgz"]

    // MARK: - Offline

    /// Block everything, then allow back the two schemes that live on this
    /// machine. Order matters: `ignore-previous-rules` only undoes what came
    /// before it.
    private static let offlineRules = """
    [
      {"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^file://"}, "action": {"type": "ignore-previous-rules"}},
      {"trigger": {"url-filter": "^data:"}, "action": {"type": "ignore-previous-rules"}},
      {"trigger": {"url-filter": "^about:"}, "action": {"type": "ignore-previous-rules"}}
    ]
    """

    private static var compiledRules: WKContentRuleList?

    /// Compiled once and kept. A failure here is not worked around: rendering
    /// without the rule list would quietly break the promise above, and a
    /// silent promise broken is worse than a conversion that did not happen.
    private static func offlineRuleList() async -> WKContentRuleList? {
        if let compiledRules { return compiledRules }
        let store = WKContentRuleListStore.default()
        let list: WKContentRuleList? = await withCheckedContinuation { go in
            store?.compileContentRuleList(forIdentifier: "myosotis-offline",
                                          encodedContentRuleList: offlineRules) { list, _ in
                go.resume(returning: list)
            }
        }
        compiledRules = list
        return list
    }

    // MARK: - The page

    /// One off-screen page, alive for one conversion.
    private final class Page: NSObject, WKNavigationDelegate {
        let window: NSWindow
        let web: WKWebView
        private var waiting: CheckedContinuation<Bool, Never>?

        init(width: Int, height: Int, rules: WKContentRuleList, opaque: Bool = true) {
            let frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            window = NSWindow(contentRect: frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
            // Far outside any screen: it composes, nobody sees it.
            window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
            window.isReleasedWhenClosed = false

            let configuration = WKWebViewConfiguration()
            configuration.userContentController.add(rules)
            web = WKWebView(frame: frame, configuration: configuration)
            // Un SVG sans fond est fait pour se poser sur autre chose : peindre
            // du blanc dessous détruirait sa principale propriété.
            if !opaque { web.setValue(false, forKey: "drawsBackground") }
            super.init()
            web.navigationDelegate = self
            window.contentView = web
            window.orderFrontRegardless()
        }

        /// Loads and waits for the page to settle. The timeout is not
        /// decoration: a page can keep a navigation open for ever, and a
        /// converter that never answers is a converter that is stuck.
        func load(_ url: URL) async -> Bool {
            let directory = url.deletingLastPathComponent()
            let ok = await withTaskGroup(of: Bool.self) { group -> Bool in
                group.addTask { @MainActor in
                    await withCheckedContinuation { go in
                        self.waiting = go
                        self.web.loadFileURL(url, allowingReadAccessTo: directory)
                    }
                }
                group.addTask {
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    return false
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            guard ok else { return false }
            // One more turn of the run loop, so a late layout or a web font
            // substitution has landed before anything is captured.
            try? await Task.sleep(nanoseconds: 350_000_000)
            return true
        }

        private func finish(_ ok: Bool) {
            guard let waiting else { return }
            self.waiting = nil
            waiting.resume(returning: ok)
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
        func webView(_ web: WKWebView, didFail navigation: WKNavigation!,
                     withError error: Error) { finish(false) }
        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) { finish(false) }

        /// How tall the page actually is, so the capture is the whole thing and
        /// not the window it happened to be loaded in.
        func contentHeight() async -> Int {
            let value = try? await web.evaluateJavaScript("""
                Math.max(document.body ? document.body.scrollHeight : 0,
                         document.documentElement.scrollHeight,
                         document.documentElement.offsetHeight)
                """)
            let height = (value as? NSNumber)?.intValue ?? 0
            // 40 000 px is where WebKit's own tiling starts to give up. A page
            // past that is cut rather than returned blank.
            return min(max(height, 1), 40_000)
        }

        /// The drawing's own size, read from the document rather than guessed.
        func svgSize() async -> CGSize? {
            let value = try? await web.evaluateJavaScript("""
                (function () {
                  var s = document.documentElement;
                  if (!s) { return null; }
                  var w = 0, h = 0;
                  try {
                    if (s.width && s.width.baseVal) { w = s.width.baseVal.value; }
                    if (s.height && s.height.baseVal) { h = s.height.baseVal.value; }
                  } catch (e) {}
                  if ((!w || !h) && s.viewBox && s.viewBox.baseVal) {
                    w = s.viewBox.baseVal.width;
                    h = s.viewBox.baseVal.height;
                  }
                  if (!w || !h) {
                    var r = s.getBoundingClientRect();
                    w = r.width; h = r.height;
                  }
                  return (w > 0 && h > 0) ? [w, h] : null;
                })()
                """)
            return WebJobs.naturalSize(from: value)
        }

        func resize(width: Int, height: Int) {
            let frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            window.setContentSize(frame.size)
            web.frame = frame
            web.layoutSubtreeIfNeeded()
        }

        func close() {
            web.navigationDelegate = nil
            window.contentView = nil
            window.orderOut(nil)
        }
    }

    // MARK: - PDF

    /// A page as PDF.
    ///
    /// `paper == nil` means one tall page the shape of the content -- a record
    /// of the page as it looks. A named paper goes through the print machinery
    /// instead, which paginates properly and honours `@media print`, because
    /// that is what a page destined for paper or for an email attachment needs.
    static func pdf(_ url: URL, paper: Paper?, to target: URL) async -> URL? {
        guard let rules = await offlineRuleList() else { return nil }
        let width = paper?.size.map { Int($0.width) } ?? 1_440
        let page = Page(width: width, height: 1_200, rules: rules)
        defer { page.close() }
        guard await page.load(url) else { return nil }

        if let paper {
            return await printed(page, paper: paper, to: target) ? target : nil
        }

        let height = await page.contentHeight()
        page.resize(width: width, height: height)
        try? await Task.sleep(nanoseconds: 150_000_000)
        let data = try? await page.web.pdf(configuration: WKPDFConfiguration())
        guard let data, !data.isEmpty, (try? data.write(to: target)) != nil else { return nil }
        return target
    }

    /// Catches the end of a print operation, which only reports back through an
    /// old-style selector.
    private final class PrintWatcher: NSObject {
        var waiting: CheckedContinuation<Bool, Never>?
        @objc func printOperationDidRun(_ operation: NSPrintOperation,
                                        success: Bool,
                                        contextInfo: UnsafeMutableRawPointer?) {
            let go = waiting
            waiting = nil
            go?.resume(returning: success)
        }
    }

    /// The print path, and the reason it is `runModal` and not `run`.
    ///
    /// `NSPrintOperation.run()` blocks the thread it is called on until the job
    /// is done. For a WKWebView the job is not done until the web process has
    /// paginated the page and answered — and it answers on the main thread,
    /// which `run()` is holding. The two wait for each other for ever. Measured,
    /// not guessed: the first version of this hung the self-test past ten
    /// minutes, right here.
    ///
    /// `runModal` returns at once and calls back, so the main thread stays free
    /// to do the work the callback is waiting on.
    private static func printed(_ page: Page, paper: Paper, to target: URL) async -> Bool {
        let info = NSPrintInfo()
        if let size = paper.size {
            info.paperSize = size
            info.topMargin = 36; info.bottomMargin = 36
            info.leftMargin = 36; info.rightMargin = 36
        }
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = target as NSURL

        let operation = page.web.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.view?.frame = NSRect(origin: .zero, size: info.paperSize)

        let watcher = PrintWatcher()
        let ok = await withTaskGroup(of: Bool.self) { group -> Bool in
            group.addTask { @MainActor in
                await withCheckedContinuation { go in
                    watcher.waiting = go
                    operation.runModal(
                        for: page.window,
                        delegate: watcher,
                        didRun: #selector(PrintWatcher.printOperationDidRun(_:success:contextInfo:)),
                        contextInfo: nil)
                }
            }
            // A guard rail, not decoration. Whatever happens inside the print
            // machinery, this function answers.
            group.addTask {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        guard ok else { return false }
        return FileManager.default.fileExists(atPath: target.path)
    }

    // MARK: - Vector

    /// An SVG rasterised at a chosen width, or at twice its own size.
    ///
    /// Twice, and not once, because an SVG has no pixels: its `width` is a
    /// drawing instruction, not a resolution. Someone who exports a 64 pt icon
    /// wants it crisp on the screen they own, and every screen worth the name
    /// has been 2x for a decade.
    ///
    /// Transparency is kept. An SVG with no background is almost always meant
    /// to sit on something, so painting it white would be destroying the file's
    /// main property.
    static func rasterize(_ url: URL, type: ImageType, width: Int?, scale: Double,
                          to target: URL) async -> URL? {
        guard let rules = await offlineRuleList() else { return nil }
        // Loaded small first, only to be asked how big it wants to be.
        let page = Page(width: 600, height: 600, rules: rules, opaque: false)
        defer { page.close() }
        guard await page.load(url) else { return nil }

        guard let natural = await page.svgSize() else { return nil }
        let pixels = width ?? Int((natural.width * max(scale, 0.1)).rounded())
        guard pixels > 0, natural.width > 0 else { return nil }
        let ratio = natural.height / natural.width
        let points = max(1, pixels)
        let tall = max(1, Int((Double(points) * ratio).rounded()))

        // The page is sized to the drawing, and the SVG told to fill it, so
        // there is no margin and no scrollbar in the capture.
        page.resize(width: points, height: tall)
        _ = try? await page.web.evaluateJavaScript("""
            (function () {
              var s = document.documentElement;
              if (!s) { return 0; }
              document.body && (document.body.style.margin = "0");
              s.setAttribute("width", "100%");
              s.setAttribute("height", "100%");
              s.style.display = "block";
              return 1;
            })()
            """)
        try? await Task.sleep(nanoseconds: 150_000_000)

        let shot = WKSnapshotConfiguration()
        shot.snapshotWidth = NSNumber(value: points)
        let image: NSImage? = await withCheckedContinuation { go in
            page.web.takeSnapshot(with: shot) { image, _ in go.resume(returning: image) }
        }
        guard let image else { return nil }
        return write(image, pixels: points, type: type, to: target)
    }

    /// How big the drawing says it is: its own width and height when it has
    /// them, otherwise the `viewBox`, which is the only other thing that
    /// carries a shape.
    private static func naturalSize(from value: Any?) -> CGSize? {
        guard let pair = value as? [Any], pair.count == 2,
              let width = (pair[0] as? NSNumber)?.doubleValue,
              let height = (pair[1] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    // MARK: - Image

    /// The whole page as one image, at a chosen viewport width.
    ///
    /// The width is the point of the thing: a page is not one picture, it is a
    /// different picture at every width. 390 is a phone, 820 a tablet, 1440 a
    /// desktop window.
    static func image(_ url: URL, type: ImageType, width: Int, to target: URL) async -> URL? {
        guard let rules = await offlineRuleList() else { return nil }
        let page = Page(width: width, height: 1_200, rules: rules)
        defer { page.close() }
        guard await page.load(url) else { return nil }

        let height = await page.contentHeight()
        page.resize(width: width, height: height)
        try? await Task.sleep(nanoseconds: 150_000_000)

        let shot = WKSnapshotConfiguration()
        // Twice the layout width: a capture at 1x looks soft next to anything
        // else on a modern screen.
        shot.snapshotWidth = NSNumber(value: width * 2)
        let image: NSImage? = await withCheckedContinuation { go in
            page.web.takeSnapshot(with: shot) { image, _ in go.resume(returning: image) }
        }
        guard let image else { return nil }
        return write(image, pixels: width * 2, type: type, to: target)
    }

    /// Écrit la capture à **exactement** la taille demandée.
    ///
    /// `WKSnapshotConfiguration.snapshotWidth` est en points, pas en pixels.
    /// L'image qui revient est donc multipliée par l'échelle de l'écran sur
    /// lequel la fenêtre hors écran se trouve. Mesuré : `snapshotWidth = 100`
    /// rend une image de 200 x 100 sur un écran 2x, et de 100 x 50 sur un 1x.
    ///
    /// Un convertisseur dont la sortie dépend du Mac qui le fait tourner n'en
    /// est pas un. Et surtout, c'est un mensonge : la pétale annonce « 1024 px »
    /// et rendait 2048 px sur un Retina. La CI, en 1x, n'en voyait rien.
    ///
    /// `tools/make-film.swift` redessine déjà ses captures dans un tampon à la
    /// taille exacte, pour cette raison précise et avec le commentaire qui le
    /// dit. C'est le même geste, là où il manquait.
    private static func write(_ image: NSImage, pixels: Int,
                              type: ImageType, to target: URL) -> URL? {
        var proposed = NSRect(origin: .zero, size: image.size)
        guard var cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
        else { return nil }
        if cg.width != pixels, let exact = redraw(cg, width: pixels) { cg = exact }
        guard let destination = CGImageDestinationCreateWithURL(
                target as CFURL, type.identifier as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(destination, cg, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return target
    }

    /// Remet une image à une largeur exacte, en gardant sa forme et son alpha.
    ///
    /// On descend presque toujours (une capture 2x vers la taille demandée),
    /// donc il n'y a aucun détail inventé : l'échantillonnage a plus de pixels
    /// que la sortie. `premultipliedLast` parce que la transparence est la
    /// raison d'être de la moitié des SVG.
    private static func redraw(_ source: CGImage, width: Int) -> CGImage? {
        guard source.width > 0, source.height > 0, width > 0 else { return nil }
        let height = max(1, Int((Double(width) * Double(source.height)
                                 / Double(source.width)).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
