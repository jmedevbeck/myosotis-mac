import AppKit

/// Files parked between two gestures.
///
/// A drag on macOS has to be one continuous gesture: the destination must be
/// on screen before you start. The shelf breaks that in two. You drop onto it,
/// go and find the destination at your leisure, and drag back out.
enum ShelfStore {

    private static let key = "shelf"
    private static let autoOpenKey = "shelfAutoOpen"
    private static let dragMovesKey = "shelfDragMoves"

    /// Whether the panel shows itself when the « Shelf » petal parks a file.
    /// Off by default: the menu entry already carries the count, which is
    /// enough to know the petal worked, and a panel appearing mid-gesture is
    /// in the way more often than not.
    static var autoOpen: Bool {
        get { UserDefaults.standard.bool(forKey: autoOpenKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoOpenKey) }
    }

    /// What happens to a file pulled out of the shelf: it moves, or it is
    /// copied and the shelf keeps its own.
    ///
    /// Before this setting the mask was `[.copy, .move, .generic]`, which let
    /// the *receiver* decide: dropping into a folder on the same disk moved
    /// the file, dropping across disks copied it. Same gesture, two outcomes,
    /// and no way to tell which you were going to get. One operation in the
    /// mask is the whole point.
    ///
    /// Moving is the default: the shelf is a step on the way somewhere, not a
    /// second home. Whichever way it is set, the row goes when the file goes.
    static var dragMoves: Bool {
        get {
            UserDefaults.standard.object(forKey: dragMovesKey) as? Bool ?? true
        }
        set { UserDefaults.standard.set(newValue, forKey: dragMovesKey) }
    }

    /// The single operation offered to whoever receives the drag. Kept here
    /// rather than in the view so the self-test can read it.
    static var dragOperation: NSDragOperation { dragMoves ? .move : .copy }

    /// Paths, not bookmarks: if a file is moved or deleted behind our back we
    /// want the entry to disappear, not to follow it somewhere unexpected.
    static var paths: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Only what is still there. The shelf survives a relaunch, but files do
    /// not necessarily.
    static var urls: [URL] {
        paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    @discardableResult
    static func add(_ incoming: [URL]) -> Int {
        var list = paths
        var added = 0
        for url in incoming {
            let path = url.standardizedFileURL.path
            guard FileManager.default.fileExists(atPath: path) else { continue }
            guard !list.contains(path) else { continue }
            list.append(path)
            added += 1
        }
        paths = list
        return added
    }

    static func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        paths = paths.filter { $0 != path }
    }

    static func clear() { paths = [] }

    static var count: Int { urls.count }
}

// MARK: - The panel

/// A small floating window listing what is on the shelf. Unlike the wheel it
/// is an ordinary panel: it has to accept clicks, start drags of its own, and
/// take drops.
@MainActor
final class ShelfController: NSObject {

    private var panel: NSPanel?
    private var stack: NSStackView?
    private var countLabel: NSTextField?
    private var clearButton: NSButton?

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        if isVisible { hide() } else { show() }
    }

    func show() {
        let panel = ensurePanel()
        refresh()
        panel.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    /// Called when the interface language changes: the panel's own chrome was
    /// built in the old language.
    func relabel() {
        panel?.title = L("Shelf")
        if isVisible { refresh() }
    }

    /// Called after the wheel has parked something. Either the panel is open
    /// and has to keep up, or the setting says to bring it up now.
    func shelfDidChange() {
        if ShelfStore.autoOpen { show() } else { refreshIfVisible() }
    }

    /// Called after the wheel has added something, so an open shelf keeps up.
    func refreshIfVisible() {
        guard isVisible else { return }
        refresh()
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let created = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 400),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel,
                        .resizable],
            backing: .buffered, defer: false)
        created.title = L("Shelf")
        created.isFloatingPanel = true
        created.level = .floating
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.minSize = NSSize(width: 260, height: 220)

        let drop = ShelfDropView()
        drop.onDrop = { [weak self] urls in
            ShelfStore.add(urls)
            self?.refresh()
        }

        // La liste. Le document d'une vue défilante est posé depuis le bas
        // tant qu'il ne dit pas le contraire -- c'est tout ce qui collait les
        // lignes de l'étagère au fond d'un panneau vide.
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        self.stack = stack

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document

        // Le pied de page reste dehors : il ne défile pas avec les fichiers,
        // et il ne se retrouve plus au milieu de la liste.
        let count = NSTextField(labelWithString: "")
        count.font = .systemFont(ofSize: 11)
        count.textColor = .secondaryLabelColor
        count.translatesAutoresizingMaskIntoConstraints = false
        countLabel = count

        let clear = NSButton(title: L("Empty the shelf"), target: self,
                             action: #selector(clearShelf))
        clear.bezelStyle = .rounded
        clear.controlSize = .small
        clear.translatesAutoresizingMaskIntoConstraints = false
        clearButton = clear

        let rule = NSBox()
        rule.boxType = .separator
        rule.translatesAutoresizingMaskIntoConstraints = false

        drop.addSubview(scroll)
        drop.addSubview(rule)
        drop.addSubview(count)
        drop.addSubview(clear)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: drop.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: drop.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: drop.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: rule.topAnchor),

            rule.leadingAnchor.constraint(equalTo: drop.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: drop.trailingAnchor),
            rule.bottomAnchor.constraint(equalTo: clear.topAnchor, constant: -8),

            count.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: 12),
            count.centerYAnchor.constraint(equalTo: clear.centerYAnchor),
            clear.trailingAnchor.constraint(equalTo: drop.trailingAnchor, constant: -10),
            clear.bottomAnchor.constraint(equalTo: drop.bottomAnchor, constant: -10),

            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.bottomAnchor.constraint(equalTo: stack.bottomAnchor),

            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.widthAnchor.constraint(equalTo: document.widthAnchor),
        ])

        created.contentView = drop
        created.center()
        panel = created
        return created
    }

    private func refresh() {
        guard let stack else { return }
        for view in stack.views { stack.removeView(view) }

        let urls = ShelfStore.urls
        countLabel?.stringValue = urls.isEmpty
            ? ""
            : L("On the shelf · %d file(s)", urls.count)
        clearButton?.isHidden = urls.isEmpty

        guard !urls.isEmpty else {
            let empty = NSTextField(labelWithString:
                L("Empty.\n\nDrag files here, or use\nthe « Shelf » petal (⇧⌃)."))
            empty.textColor = .secondaryLabelColor
            empty.font = .systemFont(ofSize: 11.5)
            empty.alignment = .left
            empty.translatesAutoresizingMaskIntoConstraints = false
            stack.addView(empty, in: .top)
            empty.widthAnchor.constraint(equalTo: stack.widthAnchor,
                                         constant: -16).isActive = true
            return
        }

        for url in urls {
            let row = ShelfItemView(url: url, onRemove: { [weak self] in
                ShelfStore.remove(url)
                self?.refresh()
            })
            stack.addView(row, in: .top)
            // Sans ça chaque ligne garde sa largeur naturelle : la croix se
            // colle à la fin du nom, et une colonne de croix alignées devient
            // une colonne en escalier.
            row.widthAnchor.constraint(equalTo: stack.widthAnchor,
                                       constant: -12).isActive = true
        }
    }

    @objc private func clearShelf() {
        ShelfStore.clear()
        refresh()
    }
}

// MARK: - Views

/// A scroll view lays its document out from the bottom up unless the document
/// says otherwise. That one missing `isFlipped` is why the shelf's rows sat at
/// the foot of an empty panel instead of starting at the top.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The panel's background, so a drop anywhere in it lands on the shelf.
private final class ShelfDropView: NSView {
    var onDrop: (([URL]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        urls(from: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let incoming = urls(from: sender)
        guard !incoming.isEmpty else { return false }
        onDrop?(incoming)
        return true
    }

    private func urls(from sender: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                      options: options)
                as? [URL]) ?? []
    }
}

/// One row: icon, name, and a drag source so it can be pulled back out.
private final class ShelfItemView: NSView, NSDraggingSource {

    private let url: URL
    private let onRemove: () -> Void
    private var hot = false { didSet { needsDisplay = true } }
    private let remove = NSButton(title: "", target: nil, action: nil)

    init(url: URL, onRemove: @escaping () -> Void) {
        self.url = url
        self.onRemove = onRemove
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 34))
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 34).isActive = true

        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: url.path))
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false

        let name = NSTextField(labelWithString: url.lastPathComponent)
        name.font = .systemFont(ofSize: 12)
        // Par le milieu, pas par la fin : l'extension dit ce qu'est le
        // fichier, c'est la dernière chose à couper.
        name.lineBreakMode = .byTruncatingMiddle
        name.toolTip = url.path
        name.translatesAutoresizingMaskIntoConstraints = false
        // Le nom est le seul à céder : c'est lui qui absorbe la largeur qui
        // reste, et c'est lui qui se tronque quand elle manque.
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let size = NSTextField(labelWithString: SizeEstimator.sourceSize([url]) ?? "")
        size.font = .systemFont(ofSize: 10.5)
        size.textColor = .tertiaryLabelColor
        size.translatesAutoresizingMaskIntoConstraints = false
        size.setContentHuggingPriority(.required, for: .horizontal)
        size.setContentCompressionResistancePriority(.required, for: .horizontal)

        remove.target = self
        remove.action = #selector(removeSelf)
        remove.image = NSImage(systemSymbolName: "xmark.circle.fill",
                               accessibilityDescription: L("Remove from the shelf"))
        remove.isBordered = false
        remove.contentTintColor = .tertiaryLabelColor
        remove.toolTip = L("Remove from the shelf")
        remove.translatesAutoresizingMaskIntoConstraints = false
        remove.setContentHuggingPriority(.required, for: .horizontal)

        addSubview(icon)
        addSubview(name)
        addSubview(size)
        addSubview(remove)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),

            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),

            size.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 8),
            size.centerYAnchor.constraint(equalTo: centerYAnchor),

            remove.leadingAnchor.constraint(equalTo: size.trailingAnchor, constant: 8),
            remove.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            remove.centerYAnchor.constraint(equalTo: centerYAnchor),
            remove.widthAnchor.constraint(equalToConstant: 16),
            remove.heightAnchor.constraint(equalToConstant: 16),
        ])

        let tracking = NSTrackingArea(rect: .zero,
                                      options: [.mouseEnteredAndExited, .activeAlways,
                                                .inVisibleRect],
                                      owner: self)
        addTrackingArea(tracking)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { hot = true }
    override func mouseExited(with event: NSEvent) { hot = false }

    /// A row of its own, not a line of text on the panel. Without a shape the
    /// eye has nothing to align on and the list reads as a heap.
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
        // Assez pour que l'œil voie une ligne, pas assez pour qu'il voie une
        // dalle. Dérivé de labelColor, donc juste dans les deux thèmes.
        NSColor.labelColor.withAlphaComponent(hot ? 0.11 : 0.05).setFill()
        path.fill()
    }

    @objc private func removeSelf() { onRemove() }

    /// Double-click shows the file where it lives. The shelf holds paths, not
    /// copies, so this is the one gesture that answers "where is it really?".
    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 2 else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Dragging out hands over the file URL and nothing else.
    override func mouseDown(with event: NSEvent) {
        // Un double-clic révèle le fichier ; il ne doit pas aussi commencer
        // un glisser, sinon le second clic part dans la session.
        guard event.clickCount == 1 else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        item.setDraggingFrame(NSRect(x: 0, y: 0, width: 32, height: 32), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    /// One operation, never a menu of them. With `[.copy, .move, .generic]`
    /// the receiver picked, so the same gesture moved the file inside one disk
    /// and copied it across two -- and the setting below would have meant
    /// nothing.
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation {
        ShelfStore.dragOperation
    }

    /// The file left: the row has to leave with it. Without this the shelf
    /// kept a line pointing at a path that no longer holds anything.
    func draggingSession(_ session: NSDraggingSession,
                         endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        guard operation.contains(.move) else { return }
        onRemove()
    }
}
