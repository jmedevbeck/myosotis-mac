import AppKit
import WebKit

/// The one window that explains the app.
///
/// Myosotis has no dock icon and no main window: everything it does starts
/// with a gesture nobody can guess -- drag a file, hold a modifier. The two
/// hint lines at the top of the menu are a reminder for someone who already
/// knows. This is for someone who does not.
///
/// Shown once, by itself, the first time the app runs, and reachable from the
/// menu for ever after.
@MainActor
final class HelpWindow {

    private static let seenKey = "seenIntro"

    /// `--selftest` runs without a bundle and must never open a window, so it
    /// is told the intro has already been seen -- the same trick
    /// `Settings.originals` uses to keep the user's own choices out of the
    /// fixtures.
    static var hasBeenSeen: Bool {
        get {
            guard !Settings.isSelfTest else { return true }
            return UserDefaults.standard.bool(forKey: seenKey)
        }
        set {
            guard !Settings.isSelfTest else { return }
            UserDefaults.standard.set(newValue, forKey: seenKey)
        }
    }

    private var window: NSWindow?
    private var film: WKWebView?

    /// First run only. Marks it seen before showing, so a crash while the
    /// window is up does not make it come back for ever.
    func showIfFirstRun() {
        guard !Self.hasBeenSeen else { return }
        Self.hasBeenSeen = true
        show()
    }

    func show() {
        let window = ensureWindow()
        window.center()
        // No dock icon means no automatic activation: without this the window
        // opens behind whatever the user was looking at.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Rebuilt from scratch, because the language can change under it and the
    /// whole content is text.
    func relabel() {
        guard let window else { return }
        let wasVisible = window.isVisible
        window.close()
        self.window = nil
        self.film = nil
        if wasVisible { show() }
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let size = NSSize(width: 560, height: 720)
        let created = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                               styleMask: [.titled, .closable, .resizable],
                               backing: .buffered, defer: false)
        created.title = L("How Myosotis works")
        created.isReleasedWhenClosed = false
        created.minSize = NSSize(width: 460, height: 420)
        created.backgroundColor = .textBackgroundColor

        // Drawn, not inherited. A window that paints its own background and
        // leaves the text transparent has to hope the two agree, and in 0.13.0
        // they did not: dark panel, invisible text. `labelColor` is defined
        // against `textBackgroundColor`, so pairing them is the one
        // combination macOS guarantees legible in both themes.
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.addSubview(scroll)

        var textTop = container.topAnchor

        // L'animation, s'il y a un bundle pour la porter. Le même fichier que
        // celui qu'on enregistre pour les réseaux, en mode « embarqué » : la
        // page y enlève son propre cadre et garde ses cinq boutons de scène.
        if let page = Bundle.main.url(forResource: "motion", withExtension: "html") {
            // `loadFileURL` ne garde pas de fragment, et la page lit le sien
            // au démarrage. On lui pose donc un drapeau avant que son script
            // ne tourne, plutôt que de bricoler l'URL.
            let configuration = WKWebViewConfiguration()
            configuration.userContentController.addUserScript(
                WKUserScript(source: "window.__myosotisEmbed = true;",
                             injectionTime: .atDocumentStart,
                             forMainFrameOnly: true))
            let film = WKWebView(frame: .zero, configuration: configuration)
            film.translatesAutoresizingMaskIntoConstraints = false
            film.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
            container.addSubview(film)
            NSLayoutConstraint.activate([
                film.topAnchor.constraint(equalTo: container.topAnchor),
                film.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                film.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                // 16/9 pour le cadre, plus la barre des cinq scènes dessous.
                film.heightAnchor.constraint(equalTo: film.widthAnchor,
                                             multiplier: 9.0 / 16.0, constant: 52),
            ])
            textTop = film.bottomAnchor
            self.film = film
        }

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: textTop),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        created.contentView = container
        container.layoutSubtreeIfNeeded()
        scroll.documentView = Self.makeTextView(width: scroll.contentSize.width)

        window = created
        return created
    }

    /// `NSTextView()` alone comes out blank in a scroll view, and that is not a
    /// detail of style: its frame is zero, so its text container is zero wide,
    /// so the layout manager has nowhere to put a single glyph. Setting it as
    /// the document view does not resize it -- a scroll view scrolls its
    /// document, it does not lay it out. Hence the empty window in 0.13.0.
    ///
    /// The five lines that matter: a real starting frame, a height free to grow,
    /// a width pinned to the scroll view, and a container that tracks that
    /// width.
    static func makeTextView(width: CGFloat) -> NSTextView {
        // TextKit 2 by default since macOS 13, and its `layoutManager` is nil
        // until something forces the fallback -- which makes the height
        // unmeasurable and the view's own sizing lazier than a plain window
        // needs. This text is 2 000 characters of static prose; TextKit 1 lays
        // it out eagerly and is the stack the recipe below was written for.
        let text = NSTextView(usingTextLayoutManager: false)
        text.frame = NSRect(x: 0, y: 0, width: width, height: 10)
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 18, height: 16)
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                              height: CGFloat.greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.containerSize =
            NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        text.textStorage?.setAttributedString(body())
        return text
    }

    /// How tall the text lays out at a given width. Zero means nothing was
    /// drawn, which is the whole bug this measures.
    static func laidOutHeight(width: CGFloat) -> CGFloat {
        measure(width: width).height
    }

    static func measure(width: CGFloat) -> (height: CGFloat, glyphs: Int,
                                            container: CGFloat, stored: Int) {
        let text = makeTextView(width: width)
        guard let container = text.textContainer,
              let manager = text.layoutManager else {
            return (0, -1, -1, text.textStorage?.length ?? -2)
        }
        manager.ensureLayout(for: container)
        let glyphs = manager.glyphRange(for: container)
        let bounds = manager.boundingRect(forGlyphRange: glyphs, in: container)
        return (max(bounds.height, text.frame.height),
                glyphs.length,
                container.size.width,
                text.textStorage?.length ?? -2)
    }

    // MARK: - The text

    private static func heading(_ s: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 16
        style.paragraphSpacing = 4
        return NSAttributedString(string: s + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ])
    }

    private static func line(_ s: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = 4
        return NSAttributedString(string: s + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style
        ])
    }

    static func body() -> NSAttributedString {
        let out = NSMutableAttributedString()
        func h(_ s: String) { out.append(heading(s)) }
        func l(_ s: String) { out.append(line(s)) }

        l(L("Myosotis converts a file where it already is. You never open it: you drag a file, hold a key, and a wheel opens under the mouse."))

        h(L("The gesture"))
        l(L("1. Start dragging a file, from the Finder or from anywhere else."))
        l(L("2. While still dragging, hold a key. The wheel opens."))
        l(L("3. Let go over a petal. That is the conversion."))
        l(L("Let go of the key instead and the wheel closes, handing the drag back to the Finder."))

        h(L("Three keys, three wheels"))
        l(L("⇧ Shift — convert: the formats this kind of file can become."))
        l(L("⌃ Control — tools: compress, resize, extract, transcribe, read aloud."))
        l(L("⇧⌃ — actions: copy, move, reveal, park on the shelf."))
        l(L("⌘ and ⌥ are left alone, because the Finder already uses them during a drag."))

        h(L("Without the mouse"))
        l(L("Arrows move through the wheel as if it were a map — the petal you reach is the one in that direction, not the next one in a list."))
        l(L("Space opens a petal's settings · ⏎ runs · ⎋ cancels."))

        h(L("What happens to your file"))
        l(L("The converted file is written next to the original, which is left alone."))
        l(L("The menu can change that: the original can go to the Trash instead, or be asked about each time. It is never deleted outright."))
        l(L("The size of the result is shown on each petal before you let go."))

        h(L("The shelf"))
        l(L("A place to put files down mid-drag, to pick them all up later. Drop them on the Shelf petal, then drag them out together."))
        l(L("Dragging out of the shelf moves the file by default. The menu can make it copy instead."))
        l(L("A tab on the edge of the screen shows how many files are on it. Rest the mouse on it to slide the shelf out, or drop a file on it."))
        l(L("Shake a file while dragging it: a bubble comes up under the cursor to shelve it."))

        h(L("Watched folders"))
        l(L("A folder can be given a recipe. Anything dropped in it is converted on its own, into a « Converted » subfolder."))

        h("ffmpeg")   // nom propre : rien à traduire
        l(L("Video, audio and WEBP need ffmpeg, which is not bundled. The menu line says whether it is there, and offers the one command that installs it."))

        h(L("Why it asks for Accessibility"))
        l(L("macOS gives an app no way to know that a drag is happening. Myosotis listens for the mouse and the modifier keys, and that listening is what needs the permission. It never types for you and never reads what you type."))

        return out
    }
}
