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

        init(width: Int, height: Int, rules: WKContentRuleList) {
            let frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            window = NSWindow(contentRect: frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
            // Far outside any screen: it composes, nobody sees it.
            window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
            window.isReleasedWhenClosed = false

            let configuration = WKWebViewConfiguration()
            configuration.userContentController.add(rules)
            web = WKWebView(frame: frame, configuration: configuration)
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
        var proposed = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
              let destination = CGImageDestinationCreateWithURL(
                target as CFURL, type.identifier as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(destination, cg, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return target
    }
}
