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
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 320),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel,
                        .resizable],
            backing: .buffered, defer: false)
        created.title = L("Shelf")
        created.isFloatingPanel = true
        created.level = .floating
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.minSize = NSSize(width: 220, height: 160)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        self.stack = stack

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = stack
        stack.translatesAutoresizingMaskIntoConstraints = false

        let drop = ShelfDropView()
        drop.onDrop = { [weak self] urls in
            ShelfStore.add(urls)
            self?.refresh()
        }
        drop.addSubview(scroll)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: drop.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: drop.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: drop.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: drop.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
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
        guard !urls.isEmpty else {
            let empty = NSTextField(labelWithString:
                L("Empty.\n\nDrag files here, or use\nthe « Shelf » petal (⇧⌃)."))
            empty.textColor = .secondaryLabelColor
            empty.font = .systemFont(ofSize: 11)
            empty.alignment = .left
            stack.addView(empty, in: .top)
            return
        }

        for url in urls {
            stack.addView(ShelfItemView(url: url, onRemove: { [weak self] in
                ShelfStore.remove(url)
                self?.refresh()
            }), in: .top)
        }

        let clear = NSButton(title: L("Empty the shelf"), target: self,
                             action: #selector(clearShelf))
        clear.bezelStyle = .inline
        clear.controlSize = .small
        stack.addView(clear, in: .bottom)
    }

    @objc private func clearShelf() {
        ShelfStore.clear()
        refresh()
    }
}

// MARK: - Views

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

    init(url: URL, onRemove: @escaping () -> Void) {
        self.url = url
        self.onRemove = onRemove
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 26))
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 26).isActive = true

        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: url.path))
        icon.imageScaling = .scaleProportionallyDown

        let label = NSTextField(labelWithString: url.lastPathComponent)
        label.font = .systemFont(ofSize: 11)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = url.path

        let remove = NSButton(title: "✕", target: self, action: #selector(removeSelf))
        remove.bezelStyle = .inline
        remove.controlSize = .small
        remove.toolTip = L("Remove from the shelf")

        let row = NSStackView(views: [icon, label, remove])
        row.orientation = .horizontal
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func removeSelf() { onRemove() }

    /// Dragging out hands over the file URL and nothing else.
    override func mouseDown(with event: NSEvent) {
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
