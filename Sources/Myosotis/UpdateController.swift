import AppKit

/// The visible half of updating: a line in the menu, one confirmation, a bar.
///
/// Deliberately not a popup. Nothing interrupts: the menu simply starts saying
/// an update is there, and nothing is downloaded until the user says so.
@MainActor
final class UpdateController {

    private(set) var available: Updater.Release?
    private var checking = false
    private var panel: NSPanel?
    private var bar: NSProgressIndicator?
    private var status: NSTextField?

    /// Six hours. The check is one small request and costs nothing, but there
    /// is no reason to make it on every menu opening.
    private static let interval: TimeInterval = 6 * 3600
    private var lastCheck: Date?

    // MARK: - Checking

    func checkOnLaunch() {
        // A moment after launch, so a slow network never delays the menu bar.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.check()
        }
    }

    func checkIfStale() {
        guard let lastCheck else { return check() }
        guard Date().timeIntervalSince(lastCheck) > Self.interval else { return }
        check()
    }

    private func check() {
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            defer { self.checking = false }
            switch await Updater.latest() {
            case .success(let release):
                self.lastCheck = Date()
                self.available = release
                if let release {
                    Updater.log.notice("update \(release.version, privacy: .public)")
                }
            case .failure:
                // Offline is not an error worth saying out loud.
                break
            }
        }
    }

    // MARK: - The menu line

    var menuTitle: String {
        guard let available else { return L("Check for updates…") }
        return L("Update available — %@", available.version)
    }

    /// Only meaningful inside a bundle: `--selftest` has no version to compare.
    var isUsable: Bool { Updater.currentVersion != nil }

    // MARK: - Installing

    func clicked() {
        guard let release = available else {
            checkNowAndReport()
            return
        }
        Task { @MainActor in
            let notes = await Updater.notes(for: release)
            // Not from inside this task: a task on the main actor runs as a
            // block on the main queue, and a modal loop started there keeps
            // that queue shut until the dialog closes. Whatever AppKit queued
            // behind it -- the text layout among others -- waited, and the
            // notes scrolled in jerks. From the run loop instead.
            RunLoop.main.perform(inModes: [.default]) {
                self.ask(release, notes: notes)
            }
        }
    }

    static func present(_ alert: NSAlert, notes box: NSScrollView?) -> NSApplication.ModalResponse {
        // A menu bar app is never the active one on its own. Without this
        // the dialog opened in a window that was not key.
        NSApp.activate(ignoringOtherApps: true)
        // The alert lays itself out on the way in. Back to the top after that.
        alert.layout()
        box.map(scrollToTop)
        return alert.runModal()
    }

    private func ask(_ release: Updater.Release, notes: [Updater.Note]) {
            let alert = NSAlert()
            alert.messageText = L("Install version %@?", release.version)
            alert.informativeText = L("Myosotis will download it, replace itself and reopen. It takes a few seconds.")
            var box: NSScrollView?
            if !notes.isEmpty {
                box = Self.notesView(notes)
                alert.accessoryView = box
            }
            alert.addButton(withTitle: L("Install"))
            alert.addButton(withTitle: L("Later"))
            guard Self.present(alert, notes: box) == .alertFirstButtonReturn else { return }
            install(release)
    }

    // MARK: - What's new

    /// Every version between the installed one and the update, newest first,
    /// as plain text in a scrolling box. Deliberately plain: the Markdown
    /// rendering it replaced cost a page of code, opened half-way down the
    /// notes and scrolled in fits and starts.
    static func notesView(_ notes: [Updater.Note]) -> NSScrollView {
        let text = notes.map { note in
            L("Version %@", note.version) + "\n" + plain(note.text)
        }.joined(separator: "\n\n")

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 260))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let size = scroll.contentSize
        // TextKit 1, laid out whole once. TextKit 2 lays out only what is on
        // screen and the rest while scrolling, which is a saving for a book
        // and a stutter for a page of notes.
        let view = NSTextView(usingTextLayoutManager: false)
        view.frame = NSRect(origin: .zero, size: size)
        view.minSize = NSSize(width: 0, height: size.height)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                              height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.containerSize = NSSize(width: size.width,
                                                   height: CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.layoutManager?.allowsNonContiguousLayout = false
        scroll.documentView = view
        view.isEditable = false
        // Not selectable: a text view keeps its caret in sight when its window
        // becomes key, and that alone was enough to move the notes.
        view.isSelectable = false
        view.font = .systemFont(ofSize: 12)
        view.textColor = .labelColor
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.string = text
        if let container = view.textContainer {
            view.layoutManager?.ensureLayout(for: container)
        }
        view.sizeToFit()
        scrollToTop(scroll)
        return scroll
    }

    static func scrollToTop(_ scroll: NSScrollView) {
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// CHANGELOG.md as text to read: the 80-column line ends joined back into
    /// sentences, the Markdown marks taken off, bullets kept as bullets.
    static func plain(_ markdown: String) -> String {
        var lines: [String] = []
        for raw in markdown.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { continue }
            let starts = line.isEmpty || line.hasPrefix("#") || line.hasPrefix("- ")
                || line.hasPrefix("|")
                || line.range(of: #"^[0-9]+\. "#, options: .regularExpression) != nil
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("- ") { line = "•  " + line.dropFirst(2) }
            for mark in ["**", "`"] { line = line.replacingOccurrences(of: mark, with: "") }
            // [texte](lien) → texte
            line = line.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1",
                                             options: .regularExpression)
            if !starts, let last = lines.last, !last.isEmpty {
                lines[lines.count - 1] = last + " " + line
            } else {
                lines.append(line)
            }
        }
        // No run of blank lines longer than one.
        return lines.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func checkNowAndReport() {
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            defer { self.checking = false }
            switch await Updater.latest() {
            case .success(let release):
                self.lastCheck = Date()
                self.available = release
                if release != nil {
                    self.clicked()
                } else {
                    self.say(L("Myosotis is up to date"))
                }
            case .failure:
                self.say(L("Could not reach GitHub"))
            }
        }
    }

    private func install(_ release: Updater.Release) {
        showPanel(version: release.version)
        let installed = Bundle.main.bundleURL

        let task = Updater.stage(release, beside: installed) { [weak self] fraction in
            Task { @MainActor in self?.setProgress(fraction) }
        }

        Task { @MainActor in
            do {
                let staged = try await task.value
                self.setProgress(1)
                self.status?.stringValue = L("Update complete — restarting")
                try await Task.sleep(nanoseconds: 900_000_000)
                try Updater.swapAndRelaunch(staged: staged, installed: installed)
                NSApp.terminate(nil)
            } catch {
                self.hidePanel()
                self.report(error)
            }
        }
    }

    private func report(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = L("The update was not installed")
        switch error {
        case Updater.Failure.notOurs:
            // The one failure that is not a hiccup.
            alert.informativeText = L("The build downloaded is not signed by this project's certificate, so it was thrown away. Nothing on your Mac was changed.")
        case Updater.Failure.offline:
            alert.informativeText = L("The download did not finish. Nothing on your Mac was changed.")
        case Updater.Failure.install(let detail):
            alert.informativeText = L("%@\n\nNothing on your Mac was changed.", detail)
        default:
            alert.informativeText = L("%@\n\nNothing on your Mac was changed.",
                                      error.localizedDescription)
        }
        alert.addButton(withTitle: L("OK"))
        alert.runModal()
    }

    private func say(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: L("OK"))
        alert.runModal()
    }

    // MARK: - The bar

    private func showPanel(version: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 104),
                            styleMask: [.titled, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = L("Updating Myosotis")
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false

        let heading = NSTextField(labelWithString: L("Version %@", version))
        heading.font = .systemFont(ofSize: 13, weight: .medium)

        let bar = NSProgressIndicator()
        bar.style = .bar
        bar.isIndeterminate = true
        bar.minValue = 0
        bar.maxValue = 1
        bar.startAnimation(nil)

        let status = NSTextField(labelWithString: L("Downloading…"))
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [heading, bar, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(stack)
        if let content = panel.contentView {
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
                stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
                bar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            ])
        }
        panel.center()
        panel.orderFrontRegardless()

        self.panel = panel
        self.bar = bar
        self.status = status
    }

    private func setProgress(_ fraction: Double) {
        guard let bar else { return }
        if bar.isIndeterminate {
            bar.stopAnimation(nil)
            bar.isIndeterminate = false
        }
        bar.doubleValue = min(max(fraction, 0), 1)
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        panel = nil
        bar = nil
        status = nil
    }
}
