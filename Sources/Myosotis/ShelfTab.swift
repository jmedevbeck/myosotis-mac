import AppKit
import OSLog

/// The shelf, one gesture away instead of two clicks in the menu bar.
///
/// Two ways in, both drawn here:
///   - a tab on the edge of the screen. It carries the count, slides the
///     shelf out when the mouse rests on it, and grows into a drop target
///     while a file is being dragged;
///   - a drop zone that comes up under the cursor when the dragged file is
///     shaken, for when the edge is too far.
@MainActor
final class ShelfTabController {

    /// The four looks of the tab. Each one is a size: the tab says what it
    /// is doing by how much room it takes.
    enum Mode: Equatable {
        case empty, resting, hovered, dragging, targeted

        var size: NSSize {
            switch self {
            case .empty:    return NSSize(width: 8, height: 56)
            case .resting:  return NSSize(width: 26, height: 66)
            case .hovered:  return NSSize(width: 30, height: 74)
            case .dragging: return NSSize(width: 44, height: 150)
            case .targeted: return NSSize(width: 54, height: 176)
            }
        }
    }

    private let shelf: ShelfController
    private var panel: NSPanel?
    private var view: ShelfTabView?
    private let zone = ShelfDropZone()

    private var hovering = false
    private var dragging = false
    private var targeted = false
    private var leaveTimer: Timer?
    private var outsideSince: TimeInterval?
    private var hoverWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    init(shelf: ShelfController) {
        self.shelf = shelf
    }

    func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: ShelfStore.didChange, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.update() } })
        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.update(animated: false) } })
        zone.onShelved = { [weak self] in self?.bounce() }
        update(animated: false)
    }

    // MARK: - What the outside tells us

    /// A file drag started or ended somewhere on screen.
    func fileDrag(_ active: Bool) {
        dragging = active
        if !active {
            targeted = false
            zone.dragEnded()
        }
        update()
    }

    /// The dragged file was shaken: bring the drop zone to the cursor.
    func shaken(at cgPoint: CGPoint) {
        guard dragging else { return }
        zone.show(at: WheelController.cocoaPoint(from: cgPoint))
    }

    /// The wheel took over the drag: the zone would only be in its way.
    func wheelOpened() { zone.hide() }

    // MARK: - Layout

    var mode: Mode {
        if dragging { return targeted ? .targeted : .dragging }
        if ShelfStore.count == 0 { return hovering ? .resting : .empty }
        return hovering ? .hovered : .resting
    }

    /// The screen with the menu bar: the one the eye goes back to.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main
    }

    private func update(animated: Bool = true) {
        let side = ShelfStore.tabSide
        guard side != .hidden, let screen else {
            panel?.orderOut(nil)
            shelf.slideAway()
            return
        }
        let panel = ensurePanel()
        let mode = self.mode
        let count = ShelfStore.count
        view?.configure(side: side, mode: mode, count: count)
        view?.toolTip = count == 0 ? L("Shelf") : L("Shelf — %d file(s)", count)

        let area = screen.visibleFrame
        let size = mode.size
        let frame = NSRect(
            x: side == .left ? area.minX : area.maxX - size.width,
            y: area.midY - size.height / 2,
            width: size.width, height: size.height)

        if !panel.isVisible {
            panel.setFrame(frame, display: false)
            panel.orderFrontRegardless()
        } else if animated, panel.frame != frame {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.1)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let created = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 26, height: 66),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        created.isFloatingPanel = true
        created.level = .floating
        created.backgroundColor = .clear
        created.isOpaque = false
        created.hasShadow = true
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.collectionBehavior = [.canJoinAllSpaces, .stationary,
                                      .fullScreenAuxiliary, .ignoresCycle]

        let tab = ShelfTabView(frame: created.contentLayoutRect)
        tab.autoresizingMask = [.width, .height]
        tab.onHover = { [weak self] inside in self?.hover(inside) }
        tab.onClick = { [weak self] in self?.clicked() }
        tab.onTarget = { [weak self] inside in
            guard let self else { return }
            self.targeted = inside
            // A drag from another app may come without the monitor knowing
            // (no Accessibility yet): the drop target still has to grow.
            if inside { self.dragging = true }
            self.update()
        }
        tab.onDrop = { [weak self] urls in
            ShelfStore.add(urls)
            self?.targeted = false
            self?.bounce()
        }
        created.contentView = tab
        view = tab
        panel = created
        return created
    }

    // MARK: - Hover

    private func hover(_ inside: Bool) {
        hovering = inside
        update()
        hoverWork?.cancel()
        guard inside, !dragging else { return }
        // A short wait, so crossing the edge on the way somewhere else does
        // not throw a panel in your face.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.slideShelf() }
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func clicked() {
        hoverWork?.cancel()
        slideShelf()
    }

    private func slideShelf() {
        // While a file is on its way the tab is a drop target, not a door.
        guard let panel, let screen, !dragging else { return }
        shelf.slide(from: panel.frame, side: ShelfStore.tabSide, within: screen.visibleFrame)
        watchForLeaving()
    }

    /// The shelf and the tab have no common window to track the mouse in, so
    /// the pointer is simply looked at a few times a second while the shelf
    /// is out. It goes once the pointer has been away from both for a moment
    /// -- never while a button is held, which would be a drag out of it.
    private func watchForLeaving() {
        leaveTimer?.invalidate()
        outsideSince = nil
        leaveTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                guard self.shelf.openedFromTab else {
                    timer.invalidate()
                    self.leaveTimer = nil
                    return
                }
                let mouse = NSEvent.mouseLocation
                let onTab = self.panel?.frame.insetBy(dx: -8, dy: -8).contains(mouse) ?? false
                let onShelf = self.shelf.frame?.insetBy(dx: -12, dy: -12).contains(mouse) ?? false
                let pressed = NSEvent.pressedMouseButtons & 1 != 0
                if onTab || onShelf || pressed {
                    self.outsideSince = nil
                    return
                }
                let now = ProcessInfo.processInfo.systemUptime
                guard let since = self.outsideSince else {
                    self.outsideSince = now
                    return
                }
                if now - since > 0.35 {
                    timer.invalidate()
                    self.leaveTimer = nil
                    self.shelf.slideAway()
                }
            }
        }
    }

    // MARK: - Feedback

    /// Something landed on the shelf: the tab gives a small nod, and the
    /// trackpad a tick if it has one.
    private func bounce() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange,
                                                         performanceTime: .now)
        view?.pulse()
        update()
    }
}

// MARK: - The tab

/// The shape the tab and the drawer share: a rounded rectangle with its
/// screen side squared off, as if slid in from behind the edge.
enum EdgeShape {
    /// Stretchable: the cap insets keep the corners round whatever size the
    /// tab or the drawer takes.
    static func mask(side: ShelfStore.Side, radius r: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1),
                            flipped: false) { rect in
            path(in: rect, side: side, radius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }

    static func path(in rect: NSRect, side: ShelfStore.Side, radius r: CGFloat) -> NSBezierPath {
        // Drawn wider than the rect on the screen side, then clipped by the
        // window: only the inner corners show as round.
        var shape = rect
        shape.size.width += r
        if side == .left { shape.origin.x -= r }
        return NSBezierPath(roundedRect: shape, xRadius: r, yRadius: r)
    }
}

/// Frosted glass with the count on it, flush with the screen edge and rounded
/// on the inside only, like something slid in from behind the screen.
final class ShelfTabView: NSView {

    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onTarget: ((Bool) -> Void)?
    var onDrop: (([URL]) -> Void)?

    private let glass = NSVisualEffectView()
    private let tint = TintView()
    private let icon = NSImageView()
    private let count = NSTextField(labelWithString: "")
    private var side: ShelfStore.Side = .right
    private var mode: ShelfTabController.Mode = .empty

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.autoresizingMask = [.width, .height]
        glass.frame = bounds
        addSubview(glass)

        tint.autoresizingMask = [.width, .height]
        tint.frame = bounds
        addSubview(tint)

        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = .labelColor
        addSubview(icon)

        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        count.alignment = .center
        count.textColor = .labelColor
        addSubview(count)

        registerForDraggedTypes([.fileURL])
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways,
                                                 .inVisibleRect],
                                       owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(side: ShelfStore.Side, mode: ShelfTabController.Mode, count number: Int) {
        let reshaped = side != self.side
        self.side = side
        self.mode = mode
        let radius = Self.radius(for: mode)
        if reshaped || radius != tint.radius || glass.maskImage == nil {
            glass.maskImage = EdgeShape.mask(side: side, radius: radius)
        }
        tint.side = side
        tint.radius = radius
        tint.lit = mode == .dragging || mode == .targeted
        tint.strong = mode == .targeted

        let big = mode == .dragging || mode == .targeted
        let symbol = big ? "tray.and.arrow.down.fill" : "tray.full.fill"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: L("Shelf"))?
            .withSymbolConfiguration(.init(pointSize: big ? 17 : 11, weight: .semibold))
        icon.contentTintColor = big ? .white : .secondaryLabelColor
        count.textColor = big ? .white : .labelColor
        count.font = .monospacedDigitSystemFont(ofSize: big ? 14 : 12, weight: .bold)
        count.stringValue = number == 0 ? "" : (number > 99 ? "99+" : "\(number)")

        icon.isHidden = mode == .empty
        count.isHidden = mode == .empty || number == 0
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // Content sits a little away from the screen edge, toward the eye.
        let inset: CGFloat = 2
        let x = side == .left ? 0 : inset
        let width = bounds.width - inset
        let iconSize: CGFloat = mode == .dragging || mode == .targeted ? 24 : 16
        let hasCount = !count.isHidden
        let total = iconSize + (hasCount ? 4 + 16 : 0)
        let top = bounds.midY + total / 2
        icon.frame = NSRect(x: x + (width - iconSize) / 2, y: top - iconSize,
                            width: iconSize, height: iconSize)
        count.frame = NSRect(x: x, y: top - total, width: width, height: 16)
    }

    /// The sliver an empty shelf leaves is too thin for the full rounding.
    static func radius(for mode: ShelfTabController.Mode) -> CGFloat {
        mode == .empty ? 4 : 10
    }

    /// A flash of the accent colour: the file is in.
    func pulse() {
        tint.flash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.tint.flash = false
        }
    }

    // Mouse

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseUp(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// One target: the icon and the number never stand in for the tab.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    // Drops

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // Our own rows dragged back onto the tab: nothing to do, and saying
        // « move » would make the row remove itself.
        guard sender.draggingSource == nil, !Self.urls(from: sender).isEmpty else { return [] }
        onTarget?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onTarget?(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let incoming = Self.urls(from: sender)
        guard sender.draggingSource == nil, !incoming.isEmpty else { return false }
        onDrop?(incoming)
        return true
    }

    static func urls(from sender: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                      options: options) as? [URL]) ?? []
    }
}

/// The accent colour poured over the glass while a file is on its way, and a
/// hairline that keeps the edge of the glass readable on any wallpaper.
private final class TintView: NSView {
    var side: ShelfStore.Side = .right { didSet { needsDisplay = true } }
    var lit = false { didSet { needsDisplay = true } }
    var strong = false { didSet { needsDisplay = true } }
    var flash = false { didSet { needsDisplay = true } }
    var radius: CGFloat = 10 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let path = EdgeShape.path(in: bounds.insetBy(dx: 0.5, dy: 0.5), side: side,
                                     radius: radius)
        let lit = self.lit || flash
        if lit {
            let accent = NSColor.controlAccentColor
            let gradient = NSGradient(starting: accent.withAlphaComponent(strong ? 0.95 : 0.8),
                                      ending: accent.blended(withFraction: 0.25, of: .black)?
                                        .withAlphaComponent(strong ? 0.95 : 0.8) ?? accent)
            gradient?.draw(in: path, angle: -90)
        }
        NSColor.white.withAlphaComponent(lit ? 0.35 : 0.18).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - The drop zone

/// What a shake brings up: a target right under the cursor, so the file does
/// not have to travel to the edge.
///
/// Drawn to stand off whatever is behind it: a deep shadow of its own, and
/// the accent ring around the card, outside it, not inside.
@MainActor
final class ShelfDropZone {

    static let log = Logger(subsystem: "dev.local.myosotis", category: "shelf")

    /// The card, and the margin around it that holds the ring and the shadow.
    static let card = NSSize(width: 210, height: 136)
    static let margin: CGFloat = 34

    var onShelved: (() -> Void)?

    private var panel: NSPanel?
    private var view: DropZoneView?
    private var hideWork: DispatchWorkItem?

    var isVisible: Bool { panel?.isVisible == true }

    func show(at point: NSPoint) {
        hideWork?.cancel()
        let panel = ensurePanel()
        view?.count = ShelfStore.count
        view?.state = .waiting
        let size = NSSize(width: Self.card.width + Self.margin * 2,
                          height: Self.card.height + Self.margin * 2)
        var frame = NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                           width: size.width, height: size.height)
        if let area = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?
            .visibleFrame {
            frame.origin.x = max(area.minX - Self.margin,
                                 min(frame.origin.x, area.maxX - size.width + Self.margin))
            frame.origin.y = max(area.minY - Self.margin,
                                 min(frame.origin.y, area.maxY - size.height + Self.margin))
        }
        Self.log.notice("zone: shown")
        // Comes in a size smaller and grows into place.
        panel.setFrame(frame.insetBy(dx: 16, dy: 12), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.2)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    /// The drag is over. If it ended on the zone, the drop is delivered after
    /// the release, so the zone waits a moment rather than vanishing under it.
    func dragEnded() {
        guard isVisible else { return }
        let delay = view?.state == .shelved ? 0.9 : 0.5
        scheduleHide(after: delay)
    }

    func hide() {
        hideWork?.cancel()
        panel?.orderOut(nil)
    }

    private func scheduleHide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let panel = self?.panel else { return }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.15
                    panel.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated {
                        // Shown again by another shake meanwhile.
                        guard panel.alphaValue == 0 else { return }
                        panel.orderOut(nil)
                    }
                })
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let created = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 200),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        created.isFloatingPanel = true
        // The same level as the drawer, which is known to take drops. The
        // first version sat at the pop-up menu level.
        created.level = .floating
        created.backgroundColor = .clear
        created.isOpaque = false
        // Its own shadow, drawn in the margin: the window's is too faint to
        // lift the card off a busy desktop.
        created.hasShadow = false
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let zone = DropZoneView(frame: created.contentLayoutRect)
        zone.autoresizingMask = [.width, .height]
        zone.onDrop = { [weak self] urls in
            let added = ShelfStore.add(urls)
            Self.log.notice("zone: dropped \(urls.count), added \(added)")
            self?.view?.count = ShelfStore.count
            self?.view?.already = added == 0
            self?.view?.state = .shelved
            self?.onShelved?()
            self?.scheduleHide(after: 0.9)
        }
        created.contentView = zone
        view = zone
        panel = created
        return created
    }
}

private final class DropZoneView: NSView {

    enum State { case waiting, targeted, shelved }

    var onDrop: (([URL]) -> Void)?
    var state: State = .waiting { didSet { refresh() } }
    var count = 0 { didSet { refresh() } }
    /// Dropped, but every file was already there: said, so the drop does not
    /// look like it was ignored.
    var already = false

    private let decor = ZoneDecor()
    private let card = NSView()
    private let glass = NSVisualEffectView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        let m = ShelfDropZone.margin

        decor.autoresizingMask = [.width, .height]
        decor.frame = bounds
        addSubview(decor)

        card.frame = bounds.insetBy(dx: m, dy: m)
        card.autoresizingMask = [.width, .height]
        addSubview(card)

        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = Self.roundMask(radius: ZoneDecor.radius)
        glass.autoresizingMask = [.width, .height]
        glass.frame = card.bounds
        card.addSubview(glass)

        icon.imageScaling = .scaleProportionallyDown
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.alignment = .center
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        for view in [icon, title, detail] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            icon.topAnchor.constraint(equalTo: card.topAnchor, constant: 22),
            icon.widthAnchor.constraint(equalToConstant: 34),
            icon.heightAnchor.constraint(equalToConstant: 34),
            title.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 8),
            title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            detail.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            detail.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
        ])
        registerForDraggedTypes([.fileURL])
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The whole card is one target: no label or icon inside it gets to be
    /// the view under the cursor instead.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    private func refresh() {
        decor.state = state
        let symbol: String
        switch state {
        case .waiting:  symbol = "tray.and.arrow.down"
        case .targeted: symbol = "tray.and.arrow.down.fill"
        case .shelved:  symbol = "checkmark.circle.fill"
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 28, weight: .medium))
        icon.contentTintColor = .controlAccentColor
        title.stringValue = state == .shelved ? L("Shelved") : L("Drop to shelve")
        if state == .shelved && already {
            detail.stringValue = L("Already on the shelf · %d in all", count)
        } else {
            detail.stringValue = count == 0 ? "" : L("On the shelf · %d file(s)", count)
        }
    }

    static func roundMask(radius r: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1),
                            flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = ShelfTabView.urls(from: sender)
        ShelfDropZone.log.notice(
            "zone: entered, own=\(sender.draggingSource != nil), files=\(urls.count)")
        guard sender.draggingSource == nil, !urls.isEmpty else { return [] }
        if state != .shelved { state = .targeted }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingSource == nil ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if state == .targeted { state = .waiting }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let incoming = ShelfTabView.urls(from: sender)
        guard sender.draggingSource == nil, !incoming.isEmpty else { return false }
        onDrop?(incoming)
        return true
    }
}

/// Behind and around the card: a deep soft shadow that lifts it off the
/// desktop, and the accent ring drawn outside its edge.
private final class ZoneDecor: NSView {
    static let radius: CGFloat = 18
    var state: DropZoneView.State = .waiting { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let m = ShelfDropZone.margin
        let card = bounds.insetBy(dx: m, dy: m)
        let cardPath = NSBezierPath(roundedRect: card, xRadius: Self.radius, yRadius: Self.radius)

        // L'ombre : portée vers le bas, large et franche.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.set()
        NSColor.windowBackgroundColor.setFill()
        cardPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        // L'anneau, dehors : un écart de 4 pt entre la carte et lui.
        let gap: CGFloat = state == .waiting ? 4 : 5
        let ringRect = card.insetBy(dx: -gap, dy: -gap)
        let ring = NSBezierPath(roundedRect: ringRect, xRadius: Self.radius + gap,
                                yRadius: Self.radius + gap)
        let accent = NSColor.controlAccentColor
        if state != .waiting {
            // Un halo derrière l'anneau quand le fichier est dessus.
            let halo = NSBezierPath(roundedRect: ringRect.insetBy(dx: -3, dy: -3),
                                    xRadius: Self.radius + gap + 3,
                                    yRadius: Self.radius + gap + 3)
            halo.lineWidth = 6
            accent.withAlphaComponent(0.3).setStroke()
            halo.stroke()
        }
        ring.lineWidth = state == .waiting ? 2.5 : 3.5
        accent.setStroke()
        ring.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
