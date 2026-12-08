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

    /// Where the edge tab sits, or nowhere.
    enum Side: String, CaseIterable {
        case left, right, hidden
    }

    private static let sideKey = "shelfTabSide"
    private static let shakeKey = "shelfShake"

    /// Right by default: the left edge is where the Finder's sidebar lives,
    /// and a file is usually dragged away from it, not towards it.
    static var tabSide: Side {
        get {
            UserDefaults.standard.string(forKey: sideKey).flatMap(Side.init) ?? .right
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: sideKey)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    /// Shaking a dragged file brings a drop zone under the cursor. On by
    /// default: nothing happens unless you shake, and nobody shakes a file
    /// by accident for long.
    static var shakeToShelve: Bool {
        get { UserDefaults.standard.object(forKey: shakeKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: shakeKey) }
    }

    /// Posted whenever what is on the shelf changes, whoever changed it: the
    /// petal, the panel, a row pulled out, the tab. One signal instead of
    /// every caller remembering every view that shows the count.
    static let didChange = Notification.Name("MyosotisShelfDidChange")

    /// Paths, not bookmarks: if a file is moved or deleted behind our back we
    /// want the entry to disappear, not to follow it somewhere unexpected.
    static var paths: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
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

// MARK: - The drawer

/// What is on the shelf, in a drawer that comes out of the edge of the
/// screen where the tab lives: the same frosted glass, flush with the edge,
/// rounded on the inside only. No title bar -- it is part of the tab, not a
/// window of its own.
///
/// It accepts clicks, starts drags of its own, and takes drops.
@MainActor
final class ShelfController: NSObject {

    static let width: CGFloat = 300
    /// DevIsland's open-panel radius.
    static let radius: CGFloat = 24

    private var panel: NSPanel?
    private var stack: NSStackView?
    private var titleLabel: NSTextField?
    private var badge: CountBadge?
    private var totalLabel: NSTextField?
    private var clearButton: NSButton?
    private var dragAll: DragAllView?
    private var glass: NSVisualEffectView?
    private var outline: EdgeOutline?
    private var side: ShelfStore.Side = .right

    var isVisible: Bool { panel?.isVisible == true }

    /// Where the drawer is on screen, for the tab to know when the mouse has
    /// left both of them.
    var frame: NSRect? { isVisible ? panel?.frame : nil }

    /// Opened by hovering the edge tab rather than from the menu. Only then
    /// does leaving it put it away again.
    private(set) var openedFromTab = false

    private var fading = false
    private var generation = 0

    override init() {
        super.init()
        // Whoever changed the shelf, an open drawer keeps up.
        NotificationCenter.default.addObserver(
            forName: ShelfStore.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfVisible() }
        }
    }

    func toggle() {
        if isVisible { hide() } else { show() }
    }

    /// From the menu: the drawer opens and stays until it is closed.
    func show() {
        open(level: nil, within: nil, pinned: true)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        openedFromTab = false
        close(panel)
    }

    /// From the tab: the drawer comes out level with it, and goes back in
    /// when the mouse leaves.
    func slide(from tab: NSRect, side: ShelfStore.Side, within area: NSRect) {
        open(level: tab.midY, within: area, pinned: false)
    }

    /// The reverse of `slide`.
    func slideAway() {
        guard let panel, panel.isVisible, openedFromTab, !fading else { return }
        openedFromTab = false
        close(panel)
    }

    /// The screen with the menu bar: the one the tab is on.
    private static var screen: NSScreen? {
        NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main
    }

    private func open(level: CGFloat?, within area: NSRect?, pinned: Bool) {
        let panel = ensurePanel()
        generation += 1
        if fading || panel.isVisible {
            // Already out, or on its way back in: it stays, and a menu click
            // turns a hovered drawer into one that stays.
            fading = false
            if pinned { openedFromTab = false }
            panel.animator().alphaValue = 1
            return
        }
        guard let area = area ?? Self.screen?.visibleFrame else { return }
        openedFromTab = !pinned
        let side = ShelfStore.tabSide == .left ? ShelfStore.Side.left : .right
        reshape(for: side)
        refresh()

        let height = idealHeight(maximum: area.height - 40)
        var target = NSRect(x: side == .left ? area.minX : area.maxX - Self.width,
                            y: (level ?? area.midY) - height / 2,
                            width: Self.width, height: height)
        target.origin.y = max(area.minY + 10, min(target.origin.y, area.maxY - height - 10))

        // Out of the edge: it starts pushed back toward it and slides in.
        var start = target
        start.origin.x += side == .left ? -40 : 40
        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func close(_ panel: NSPanel) {
        fading = true
        generation += 1
        let mine = generation
        var end = panel.frame
        end.origin.x += side == .left ? -30 : 30
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Brought back meanwhile.
                guard let self, self.generation == mine else { return }
                self.fading = false
                panel.orderOut(nil)
                panel.alphaValue = 1
            }
        })
    }

    /// Tall enough for every row, up to what the screen allows: past that,
    /// the list scrolls.
    private func idealHeight(maximum: CGFloat) -> CGFloat {
        let rows = CGFloat(ShelfStore.count)
        let chrome: CGFloat = 44 + 44 + 12
        let wanted = rows == 0 ? 170 : chrome + rows * 35
        return min(max(wanted, 150), min(maximum, 520))
    }

    /// Called when the interface language changes.
    func relabel() {
        titleLabel?.stringValue = L("Shelf")
        clearButton.map(Self.styleClear)
        if isVisible { refresh() }
    }

    /// Called after the wheel has parked something. Either the drawer is
    /// open and has to keep up, or the setting says to bring it out now.
    func shelfDidChange() {
        if ShelfStore.autoOpen { show() } else { refreshIfVisible() }
    }

    func refreshIfVisible() {
        guard isVisible, let panel else { return }
        refresh()
        // The drawer follows its content: a row more, a row taller.
        guard let area = Self.screen?.visibleFrame else { return }
        let height = idealHeight(maximum: area.height - 40)
        guard abs(panel.frame.height - height) > 1 else { return }
        var frame = panel.frame
        frame.origin.y += (frame.height - height) / 2
        frame.size.height = height
        frame.origin.y = max(area.minY + 10, min(frame.origin.y, area.maxY - height - 10))
        panel.animator().setFrame(frame, display: true)
    }

    private func reshape(for side: ShelfStore.Side) {
        guard side != self.side || glass?.maskImage == nil else { return }
        self.side = side
        glass?.maskImage = EdgeShape.mask(side: side, radius: Self.radius)
        outline?.side = side
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let created = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        created.isFloatingPanel = true
        created.level = .floating
        created.backgroundColor = .clear
        created.isOpaque = false
        created.hasShadow = true
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        created.appearance = Island.appearance

        let drop = ShelfDropView()
        drop.onDrop = { urls in ShelfStore.add(urls) }

        let glass = Island.glass()
        glass.maskImage = EdgeShape.mask(side: side, radius: Self.radius)
        glass.translatesAutoresizingMaskIntoConstraints = false
        self.glass = glass

        let outline = EdgeOutline()
        outline.radius = Self.radius
        outline.side = side
        outline.translatesAutoresizingMaskIntoConstraints = false
        self.outline = outline

        // En-tête : l'icône, le nom, le nombre, et de quoi fermer.
        let icon = NSImageView(image: NSImage(systemSymbolName: "tray.full.fill",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.contentTintColor = Island.textSecondary
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: L("Shelf"))
        title.font = .systemFont(ofSize: 12.5, weight: .semibold)
        title.textColor = Island.text
        title.translatesAutoresizingMaskIntoConstraints = false
        titleLabel = title

        let badge = CountBadge()
        badge.translatesAutoresizingMaskIntoConstraints = false
        self.badge = badge

        let close = NSButton(title: "", target: self, action: #selector(closeClicked))
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("Cancel"))
        close.symbolConfiguration = .init(pointSize: 10, weight: .bold)
        close.isBordered = false
        close.contentTintColor = Island.textSecondary
        close.translatesAutoresizingMaskIntoConstraints = false

        let topRule = NSBox()
        topRule.boxType = .separator
        topRule.translatesAutoresizingMaskIntoConstraints = false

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

        // Le pied de page reste dehors : il ne défile pas avec les fichiers.
        let total = NSTextField(labelWithString: "")
        total.font = .systemFont(ofSize: 10, weight: .medium)
        total.textColor = Island.textSecondary
        total.translatesAutoresizingMaskIntoConstraints = false
        totalLabel = total

        let clear = NSButton(title: "", target: self, action: #selector(clearShelf))
        clear.isBordered = false
        Self.styleClear(clear)
        clear.translatesAutoresizingMaskIntoConstraints = false
        clearButton = clear

        let dragAll = DragAllView()
        dragAll.translatesAutoresizingMaskIntoConstraints = false
        self.dragAll = dragAll

        let bottomRule = NSBox()
        bottomRule.boxType = .separator
        bottomRule.translatesAutoresizingMaskIntoConstraints = false

        drop.addSubview(glass)
        // Le liseré et la teinte vont sous le contenu, sur le verre.
        drop.addSubview(outline)
        for view in [icon, title, badge, total, close, topRule, scroll, bottomRule, dragAll,
                     clear] as [NSView] {
            drop.addSubview(view)
        }

        // Le contenu s'écarte un peu du bord de l'écran, vers l'œil.
        let edgeInset: CGFloat = 4
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: drop.topAnchor),
            glass.bottomAnchor.constraint(equalTo: drop.bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: drop.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: drop.trailingAnchor),
            outline.topAnchor.constraint(equalTo: drop.topAnchor),
            outline.bottomAnchor.constraint(equalTo: drop.bottomAnchor),
            outline.leadingAnchor.constraint(equalTo: drop.leadingAnchor),
            outline.trailingAnchor.constraint(equalTo: drop.trailingAnchor),

            icon.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: 14 + edgeInset),
            icon.centerYAnchor.constraint(equalTo: drop.topAnchor, constant: 22),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            title.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            badge.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 8),
            badge.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: drop.trailingAnchor, constant: -14 - edgeInset),
            close.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            total.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -10),
            total.centerYAnchor.constraint(equalTo: icon.centerYAnchor),

            topRule.topAnchor.constraint(equalTo: drop.topAnchor, constant: 43),
            topRule.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: 10),
            topRule.trailingAnchor.constraint(equalTo: drop.trailingAnchor, constant: -10),

            scroll.topAnchor.constraint(equalTo: topRule.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: edgeInset),
            scroll.trailingAnchor.constraint(equalTo: drop.trailingAnchor, constant: -edgeInset),
            scroll.bottomAnchor.constraint(equalTo: bottomRule.topAnchor),

            bottomRule.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: 10),
            bottomRule.trailingAnchor.constraint(equalTo: drop.trailingAnchor, constant: -10),
            bottomRule.bottomAnchor.constraint(equalTo: drop.bottomAnchor, constant: -40),

            dragAll.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: 12 + edgeInset),
            dragAll.centerYAnchor.constraint(equalTo: drop.bottomAnchor, constant: -20),
            clear.trailingAnchor.constraint(equalTo: drop.trailingAnchor, constant: -14 - edgeInset),
            clear.centerYAnchor.constraint(equalTo: dragAll.centerYAnchor),

            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.bottomAnchor.constraint(equalTo: stack.bottomAnchor),

            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.widthAnchor.constraint(equalTo: document.widthAnchor),
        ])

        created.contentView = drop
        panel = created
        return created
    }

    /// « Vider » as a quiet link, not a push button: emptying is the action
    /// to take least often, and on the island only what is alive gets aqua.
    private static func styleClear(_ button: NSButton) {
        button.attributedTitle = NSAttributedString(
            string: L("Empty the shelf"),
            attributes: [.foregroundColor: Island.textSecondary,
                         .font: NSFont.systemFont(ofSize: 11, weight: .medium)])
    }

    private func refresh() {
        guard let stack else { return }
        for view in stack.views { stack.removeView(view) }

        let urls = ShelfStore.urls
        badge?.count = urls.count
        badge?.isHidden = urls.isEmpty
        totalLabel?.stringValue = urls.isEmpty
            ? ""
            : (SizeEstimator.sourceSize(urls) ?? L("On the shelf · %d file(s)", urls.count))
        clearButton?.isHidden = urls.isEmpty
        dragAll?.isHidden = urls.isEmpty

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
            let row = ShelfItemView(url: url, onRemove: {
                ShelfStore.remove(url)
            })
            stack.addView(row, in: .top)
            // Sans ça chaque ligne garde sa largeur naturelle : la croix se
            // colle à la fin du nom, et une colonne de croix alignées devient
            // une colonne en escalier.
            row.widthAnchor.constraint(equalTo: stack.widthAnchor,
                                       constant: -12).isActive = true
        }
    }

    @objc private func closeClicked() { hide() }

    @objc private func clearShelf() {
        ShelfStore.clear()
    }
}

/// The island's tint and lit rim over the drawer's glass, rounded where the
/// glass is.
final class EdgeOutline: NSView {
    var side: ShelfStore.Side = .right { didSet { needsDisplay = true } }
    var radius: CGFloat = 14 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        Island.paint(EdgeShape.path(in: bounds.insetBy(dx: 0.5, dy: 0.5), side: side,
                                    radius: radius), in: bounds)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The count beside the title, as the Mac draws one in a sidebar: a grey
/// capsule, the number centred in it by measurement -- a text field with a
/// rounded layer behind it put the digit off centre, the field's own line
/// height not being the capsule's.
final class CountBadge: NSView {
    var count = 0 {
        didSet {
            isHidden = count == 0
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    private var text: String { count > 999 ? "999+" : "\(count)" }
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

    override var intrinsicContentSize: NSSize {
        let width = (text as NSString).size(withAttributes: [.font: Self.font]).width
        return NSSize(width: max(20, ceil(width) + 12), height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2,
                                   yRadius: bounds.height / 2)
        NSColor.white.withAlphaComponent(0.16).setFill()
        capsule.fill()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.font, .foregroundColor: Island.text,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        // Centré sur la hauteur des chiffres (hauteur de capitale), pas sur la
        // boîte de la ligne, qui garde de la place pour les jambages.
        // `draw(at:)` pose le bas de la ligne, et la ligne de base est sous
        // le jambage ascendant : à la hauteur de ligne moins l'ascendant.
        // Prendre le seul jambage descendant oubliait l'interligne, et le
        // chiffre montait.
        let baseline = bounds.midY - Self.font.capHeight / 2
        let origin = NSPoint(x: bounds.midX - size.width / 2,
                             y: baseline - (size.height - Self.font.ascender))
        (text as NSString).draw(at: origin, withAttributes: attributes)
    }
}

/// « Tout glisser » : a chip that is a drag source for every file on the
/// shelf at once, to drop them all in one folder or one mail.
private final class DragAllView: NSView, NSDraggingSource {

    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private var hot = false { didSet { needsDisplay = true } }
    private var carried: [URL] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = L("Drag every file out at once")
        icon.image = NSImage(systemSymbolName: "square.stack.3d.up.fill",
                             accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        icon.contentTintColor = Island.textSecondary
        label.stringValue = L("Drag all")
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = Island.text
        for view in [icon, label] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways,
                                                 .inVisibleRect],
                                       owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        (hot ? Island.elevated : Island.chipFill).setFill()
        path.fill()
        Island.chipStroke.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func mouseEntered(with event: NSEvent) { hot = true }
    override func mouseExited(with event: NSEvent) { hot = false }

    override func mouseDown(with event: NSEvent) {
        carried = ShelfStore.urls
        guard !carried.isEmpty else { return }
        // Les icônes en pile, légèrement décalées : on voit qu'on en porte
        // plusieurs.
        let items = carried.enumerated().map { index, url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(min(index, 4)) * 4
            item.setDraggingFrame(NSRect(x: offset, y: -offset, width: 32, height: 32),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .pile
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        ShelfStore.dragOperation
    }

    /// Moved out: they leave the shelf together, as one row would alone.
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        defer { carried = [] }
        guard operation.contains(.move) else { return }
        for url in carried where !FileManager.default.fileExists(atPath: url.path) {
            ShelfStore.remove(url)
        }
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
