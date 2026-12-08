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
            case .resting:  return NSSize(width: 26, height: 68)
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

        guard let frame = frame(for: mode) else { return }

        if !panel.isVisible {
            panel.setFrame(frame, display: false)
            panel.orderFrontRegardless()
        } else if animated, panel.frame != frame {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    /// Where the tab sits for a given look: on its edge, centred vertically.
    private func frame(for mode: Mode) -> NSRect? {
        let side = ShelfStore.tabSide
        guard side != .hidden, let area = screen?.visibleFrame else { return nil }
        let size = mode.size
        return NSRect(x: side == .left ? area.minX : area.maxX - size.width,
                      y: area.midY - size.height / 2,
                      width: size.width, height: size.height)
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

    /// Enter and exit events are not trusted on their own. The tab changes
    /// size under the pointer when it is hovered, and the tracking area
    /// follows the frame mid-animation: AppKit then sends exit, enter, exit…
    /// and an empty tab, which grows the most, shook open and shut. The
    /// pointer is asked where it really is, against the size the tab is
    /// growing to.
    private func hover(_ inside: Bool) {
        let mouse = NSEvent.mouseLocation
        let current = panel?.frame ?? .zero
        let grown = frame(for: dragging ? mode : (ShelfStore.count == 0 ? .resting : .hovered))
        let really = inside
            || current.insetBy(dx: -2, dy: -2).contains(mouse)
            || (hovering && (grown?.insetBy(dx: -2, dy: -2).contains(mouse) ?? false))
        guard really != hovering else { return }
        hovering = really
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

/// The look of DevIsland's « Obsidian Glass », so the shelf and the island
/// read as the same family: one dark glass, an aqua accent, a lit rim.
enum Island {
    static func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }
    /// The glass tint, #101113, translucent so the desktop still lives through.
    static let background = hex(0x101113, 0.74)
    /// The highlight is the Mac's own: the accent colour chosen in System
    /// Settings, as on a selected row. DevIsland's aqua read as green here,
    /// louder than a highlight should be.
    static var accent: NSColor { .controlAccentColor }
    static var accentDeep: NSColor {
        NSColor.controlAccentColor.blended(withFraction: 0.18, of: .black) ?? .controlAccentColor
    }
    /// Ink on the accent: white, as on a selected row.
    static let onAccent = NSColor.white
    static let text = hex(0xF4F5F7)
    static let textSecondary = hex(0x989DA6)
    static let elevated = hex(0x292C32, 0.9)
    static let chipFill = NSColor.white.withAlphaComponent(0.11)
    static let chipStroke = NSColor.white.withAlphaComponent(0.16)

    /// Everything here is dark glass whatever the system theme, as on the
    /// island: label colours then come out white on their own.
    static let appearance = NSAppearance(named: .darkAqua)

    static func glass() -> NSVisualEffectView {
        let glass = NSVisualEffectView()
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = appearance
        return glass
    }

    /// The tint over the glass, or the aqua when lit, then the rim: a light
    /// edge, brighter at the top, the « drop of water » of the island.
    static func paint(_ path: NSBezierPath, in bounds: NSRect, lit: Bool = false,
                      strong: Bool = false) {
        if lit {
            NSGradient(starting: accent.withAlphaComponent(strong ? 1 : 0.92),
                       ending: accentDeep.withAlphaComponent(strong ? 1 : 0.92))?
                .draw(in: path, angle: -90)
        } else {
            background.setFill()
            path.fill()
        }
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGradient(starting: NSColor.white.withAlphaComponent(lit ? 0.25 : 0.07),
                   ending: NSColor.white.withAlphaComponent(0))?
            .draw(in: NSRect(x: bounds.minX, y: bounds.maxY - min(60, bounds.height * 0.5),
                             width: bounds.width, height: min(60, bounds.height * 0.5)),
                  angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(lit ? 0.4 : 0.16).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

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

    private let glass = Island.glass()
    private let tint = TintView()
    private let icon = NSImageView()
    private let count = NSTextField(labelWithString: "")
    private var side: ShelfStore.Side = .right
    private var mode: ShelfTabController.Mode = .empty

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        appearance = Island.appearance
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
        icon.contentTintColor = big ? Island.onAccent : Island.textSecondary
        count.textColor = big ? Island.onAccent : Island.text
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
        mode == .empty ? 4 : 12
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
        Island.paint(path, in: bounds, lit: lit || flash, strong: strong)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - The drop zone

/// What a shake brings up: a target right under the cursor, so the file does
/// not have to travel to the edge.
///
/// A bubble of the island's dark glass, drawn to stand off whatever is
/// behind it: a deep shadow of its own, and the aqua ring around it, outside,
/// not inside.
@MainActor
final class ShelfDropZone {

    static let log = Logger(subsystem: "dev.local.myosotis", category: "shelf")

    /// The card, and the margin around it that holds the ring and the shadow.
    static let card = NSSize(width: 128, height: 128)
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
        // Rises a few points into place. Not grown from smaller: the round
        // glass mask is drawn for one size.
        panel.setFrame(frame.offsetBy(dx: 0, dy: -10), display: false)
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
        let side = Self.card.width + Self.margin * 2
        let created = NSPanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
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
        created.appearance = Island.appearance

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
    private let glass = Island.glass()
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

        glass.maskImage = Self.circleMask(diameter: ShelfDropZone.card.width)
        glass.autoresizingMask = [.width, .height]
        glass.frame = card.bounds
        card.addSubview(glass)
        let skin = BubbleSkin(frame: card.bounds)
        skin.autoresizingMask = [.width, .height]
        card.addSubview(skin)

        icon.imageScaling = .scaleProportionallyDown
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = Island.text
        title.alignment = .center
        detail.font = .systemFont(ofSize: 10, weight: .medium)
        detail.textColor = Island.textSecondary
        detail.alignment = .center
        for view in [icon, title, detail] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            icon.topAnchor.constraint(equalTo: card.topAnchor, constant: 26),
            icon.widthAnchor.constraint(equalToConstant: 30),
            icon.heightAnchor.constraint(equalToConstant: 30),
            title.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 6),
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

    /// The whole bubble is one target: no label or icon inside it gets to be
    /// the view under the cursor instead. The margin around it counts too --
    /// a file let go just beside the ring was meant for it.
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
            .withSymbolConfiguration(.init(pointSize: 24, weight: .semibold))
        icon.contentTintColor = Island.accent
        title.stringValue = state == .shelved ? (already ? L("Already there") : L("Shelved"))
                                               : L("Shelve")
        detail.stringValue = count == 0 ? "" : L("%d on the shelf", count)
    }

    static func circleMask(diameter d: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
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

/// Behind and around the bubble: a deep soft shadow that lifts it off the
/// desktop, the island's tint and rim on the glass, and the aqua ring drawn
/// outside its edge.
private final class ZoneDecor: NSView {
    var state: DropZoneView.State = .waiting { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let m = ShelfDropZone.margin
        let bubble = bounds.insetBy(dx: m, dy: m)
        let bubblePath = NSBezierPath(ovalIn: bubble)

        // L'ombre : portée vers le bas, large et franche.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.set()
        NSColor.black.setFill()
        bubblePath.fill()
        NSGraphicsContext.restoreGraphicsState()

        // L'anneau, dehors : un écart entre la bulle et lui.
        let gap: CGFloat = state == .waiting ? 5 : 6
        let ringRect = bubble.insetBy(dx: -gap, dy: -gap)
        if state != .waiting {
            // Un halo derrière l'anneau quand le fichier est dessus.
            let halo = NSBezierPath(ovalIn: ringRect.insetBy(dx: -3, dy: -3))
            halo.lineWidth = 7
            Island.accent.withAlphaComponent(0.3).setStroke()
            halo.stroke()
        }
        let ring = NSBezierPath(ovalIn: ringRect)
        ring.lineWidth = state == .waiting ? 2.5 : 3.5
        Island.accent.setStroke()
        ring.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The island's tint and rim, over the bubble's glass.
private final class BubbleSkin: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Island.paint(NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)), in: bounds)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
