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
            let alert = NSAlert()
            alert.messageText = L("Install version %@?", release.version)
            alert.informativeText = L("Myosotis will download it, replace itself and reopen. It takes a few seconds.")
            if !notes.isEmpty {
                alert.accessoryView = Self.notesView(notes)
            }
            alert.addButton(withTitle: L("Install"))
            alert.addButton(withTitle: L("Later"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            self.install(release)
        }
    }

    // MARK: - What's new

    /// Every version between the installed one and the update, newest first,
    /// in a scrolling box: three skipped versions can be a long read.
    private static func notesView(_ notes: [Updater.Note]) -> NSView {
        let text = NSMutableAttributedString()
        for (index, note) in notes.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: "\n\n")) }
            text.append(NSAttributedString(string: L("Version %@", note.version) + "\n",
                                           attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold),
                                                        .foregroundColor: NSColor.labelColor]))
            text.append(render(note.text))
        }

        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 260))
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.textStorage?.setAttributedString(text)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 260))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = view
        return scroll
    }

    /// The little Markdown CHANGELOG.md uses: "###" headings, "-" bullets,
    /// and inline bold, italics, code and links.
    private static func render(_ markdown: String) -> NSAttributedString {
        let body = NSFont.systemFont(ofSize: 12)
        let out = NSMutableAttributedString()
        for (index, raw) in markdown.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index > 0 { out.append(NSAttributedString(string: "\n")) }
            var line = String(raw)
            var font = body
            if line.hasPrefix("### ") {
                line.removeFirst(4)
                font = .systemFont(ofSize: 12, weight: .semibold)
            } else if line.hasPrefix("- ") {
                line = "•  " + line.dropFirst(2)
            }
            let options = AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace)
            let parsed = (try? NSMutableAttributedString(
                AttributedString(markdown: line, options: options)))
                ?? NSMutableAttributedString(string: line)
            let range = NSRange(location: 0, length: parsed.length)
            parsed.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            // Keep the parser's bold and italics, at the size chosen here.
            parsed.enumerateAttribute(.font, in: range) { value, sub, _ in
                let traits = (value as? NSFont)?.fontDescriptor.symbolicTraits ?? []
                let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
                parsed.addAttribute(.font, value: NSFont(descriptor: descriptor, size: font.pointSize) ?? font,
                                    range: sub)
            }
            parsed.enumerateAttribute(.inlinePresentationIntent, in: range) { value, sub, _ in
                guard let raw = value as? UInt,
                      InlinePresentationIntent(rawValue: raw).contains(.stronglyEmphasized) ||
                      InlinePresentationIntent(rawValue: raw).contains(.emphasized) else { return }
                var traits: NSFontDescriptor.SymbolicTraits = []
                let intent = InlinePresentationIntent(rawValue: raw)
                if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
                if intent.contains(.emphasized) { traits.insert(.italic) }
                let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
                parsed.addAttribute(.font, value: NSFont(descriptor: descriptor, size: font.pointSize) ?? font,
                                    range: sub)
            }
            out.append(parsed)
        }
        return out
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
