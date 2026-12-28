import AppKit
import ApplicationServices

/// Watches the whole session for "a file is being dragged while a modifier is held".
///
/// Windows exposes a shell hook for this; macOS exposes nothing like it, so we
/// take the two things the system does give us:
///   1. a CGEventTap (needs the Accessibility permission) for the mouse and the
///      modifier keys, session-wide;
///   2. the system drag pasteboard, which is readable *while* a drag is live and
///      hands us the file URLs without the wheel having to be a drop target.
final class DragMonitor {
    enum Phase { case idle, dragging, wheelOpen }

    /// What the keyboard asks of an open wheel. The mouse stays held down the
    /// whole time, so these only ever arrive mid-drag.
    enum Key {
        /// A direction on screen, not a step in a list: the wheel reads it
        /// against where the selected petal actually sits.
        case up, down, left, right
        /// Opens or closes the settings band whatever petal we are on, for the
        /// petals where no arrow points straight out of the wheel.
        case options
        case commit, cancel
    }

    var onOpen: ((CGPoint, [URL], Ring) -> Void)?
    var onMove: ((CGPoint) -> Void)?
    var onRingChange: ((Ring) -> Void)?
    var onCommit: ((CGPoint) -> Void)?
    var onKey: ((Key) -> Void)?
    var onCancel: (() -> Void)?
    /// A drag carrying files has started (true) or ended (false). Any drag:
    /// the edge tab grows for it whether or not a modifier is held.
    var onFileDrag: ((Bool) -> Void)?
    /// The dragged files were shaken. Called once per drag at most.
    var onShake: ((CGPoint) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var phase: Phase = .idle
    private var mouseDown = false
    private var urls: [URL] = []
    private var fileDrag = FileDragDetector()
    /// Where the button went down, and whether a wheel key was already held
    /// then: ⇧-click is how the Finder extends a selection.
    private var pressLocation = CGPoint.zero
    private var heldAtPress = false
    private var shake = ShakeDetector()

    var isRunning: Bool { tap != nil }

    // MARK: - Permission

    static func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // MARK: - Lifecycle

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard Self.hasAccessibilityPermission() else { return false }

        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let machPort = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            // Not listen-only: when the wheel is open, the release has to be
            // swallowed. See `handle`.
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: myosotisTapCallback,
            userInfo: refcon
        ) else { return false }

        tap = machPort
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, machPort, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: machPort, enable: true)
        return true
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        source = nil
        tap = nil
        phase = .idle
    }

    // MARK: - Event handling

    /// Returns true when the event must be swallowed instead of passed on.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false

        case .leftMouseDown:
            mouseDown = true
            phase = .idle
            urls = []
            pressLocation = event.location
            heldAtPress = Self.ring(for: event.flags) != nil
            endFileDrag()
            fileDrag.press(count: NSPasteboard(name: .drag).changeCount)
            shake.reset()
            return false

        case .leftMouseDragged:
            guard mouseDown else { return false }
            if phase == .wheelOpen {
                onMove?(event.location)
            } else {
                phase = .dragging
                noticeFileDrag()
                if fileDrag.active, ShelfStore.shakeToShelve,
                   shake.feed(x: event.location.x,
                              at: ProcessInfo.processInfo.systemUptime) {
                    let location = event.location
                    DispatchQueue.main.async { [weak self] in self?.onShake?(location) }
                }
                tryOpen(at: event.location, flags: event.flags)
            }
            return false

        case .flagsChanged:
            // Let go and pressed again: that is a request, not a selection.
            if Self.ring(for: event.flags) == nil { heldAtPress = false }
            switch phase {
            case .dragging:
                noticeFileDrag()
                tryOpen(at: event.location, flags: event.flags)
            case .wheelOpen:
                if let ring = Self.ring(for: event.flags) {
                    onRingChange?(ring)
                } else {
                    phase = .dragging
                    onCancel?()
                }
            case .idle:
                break
            }
            return false

        case .leftMouseUp:
            mouseDown = false
            endFileDrag()
            guard phase == .wheelOpen else {
                phase = .idle
                urls = []
                return false
            }
            let location = event.location
            phase = .idle
            urls = []
            // The drag underneath is still the Finder's. Letting the release
            // through completes the drop wherever the cursor happens to be --
            // and on one volume a Finder drop MOVES the file, so the original
            // leaves its folder. Swallow it and cancel the drag instead.
            Self.cancelSystemDrag()
            // Off the tap callback: a slow callback gets the whole tap disabled.
            DispatchQueue.main.async { [weak self] in self?.onCommit?(location) }
            return true

        case .keyDown:
            // Only while the wheel is up. Everywhere else the keyboard is none
            // of our business, and swallowing a key there would be a bug felt
            // across the whole session.
            guard phase == .wheelOpen else { return false }
            // Our own synthetic Escape comes back through this tap. It is
            // marked, so it is never mistaken for the user pressing Escape.
            guard event.getIntegerValueField(.eventSourceUserData) != Self.marker
            else { return false }
            guard let key = Self.key(for: event) else { return false }

            if key == .commit {
                phase = .idle
                urls = []
                Self.cancelSystemDrag()
                DispatchQueue.main.async { [weak self] in self?.onKey?(.commit) }
                return true
            }
            if key == .cancel {
                // The drag stays alive and goes back to the Finder, exactly as
                // when the modifier is released.
                phase = .dragging
                DispatchQueue.main.async { [weak self] in self?.onCancel?() }
                return true
            }
            DispatchQueue.main.async { [weak self] in self?.onKey?(key) }
            return true

        default:
            return false
        }
    }

    /// Arrow keys walk the ring, Return fires, Escape closes. Taken from the
    /// key code rather than the character, so it works on any layout.
    static func key(for event: CGEvent) -> Key? {
        switch event.getIntegerValueField(.keyboardEventKeycode) {
        case 123: return .left            // ←
        case 124: return .right           // →
        case 126: return .up              // ↑
        case 125: return .down            // ↓
        case 49, 48: return .options      // Space, Tab
        case 36, 76: return .commit       // Return, keypad Enter
        case 53: return .cancel           // Escape
        default: return nil
        }
    }

    /// Stamped on the events Myosotis posts itself, so the tap can tell them
    /// from the user's.
    private static let marker: Int64 = 0x0C05ACE

    /// Same value, readable by the self-test so it can check the marking.
    static var markerForTests: Int64 { marker }

    /// Escape is what cancels a Finder drag. Sent with no modifiers, because the
    /// user is still holding the ones that opened the wheel.
    static func cancelSystemDrag() {
        let source = CGEventSource(stateID: .hidSystemState)
        let escape: CGKeyCode = 53
        for down in [true, false] {
            guard let key = CGEvent(keyboardEventSource: source,
                                    virtualKey: escape, keyDown: down) else { continue }
            key.flags = []
            key.setIntegerValueField(.eventSourceUserData, value: marker)
            key.post(tap: .cgSessionEventTap)
        }
    }

    /// Cheap until the pasteboard actually changes: one integer compared per
    /// mouse move, and the URLs are only looked at once.
    private func noticeFileDrag() {
        guard !fileDrag.active else { return }
        let board = NSPasteboard(name: .drag)
        guard fileDrag.feed(count: board.changeCount,
                            at: ProcessInfo.processInfo.systemUptime,
                            hasFiles: { !Self.fileURLs(on: board).isEmpty }) else { return }
        DispatchQueue.main.async { [weak self] in self?.onFileDrag?(true) }
    }

    private func endFileDrag() {
        guard fileDrag.active else { return }
        fileDrag.end()
        DispatchQueue.main.async { [weak self] in self?.onFileDrag?(false) }
    }

    private func tryOpen(at location: CGPoint, flags: CGEventFlags) {
        guard let ring = Self.ring(for: flags),
              Self.mayOpen(fileDrag: fileDrag.active, heldAtPress: heldAtPress,
                           travel: hypot(location.x - pressLocation.x,
                                         location.y - pressLocation.y)) else { return }
        urls = Self.draggedFileURLs()
        guard !urls.isEmpty else { return }
        phase = .wheelOpen
        onOpen?(location, urls, ring)
    }

    /// How far a drag that began with ⇧ or ⌃ already down has to go before
    /// it is a drag and not a hand that trembled on a ⇧-click.
    static let travelWithKeyHeld: CGFloat = 20

    /// Whether this gesture may open the wheel.
    ///
    /// A mouse that moves a pixel while pressed sends drag events, even on a
    /// plain ⇧-click that selects a second file. Two rules keep the wheel out
    /// of that: a real file drag must have started in this very gesture (the
    /// drag pasteboard changed since the button went down -- otherwise the
    /// wheel opened on the files of the *previous* drag), and a key that was
    /// already held at the click asks for some distance first.
    static func mayOpen(fileDrag: Bool, heldAtPress: Bool, travel: CGFloat) -> Bool {
        fileDrag && (!heldAtPress || travel >= travelWithKeyHeld)
    }

    /// Which ring a drag's modifiers ask for, or nil to stay out of the way.
    ///
    /// The tap passes modifiers straight through, so the Finder acts on them
    /// whatever Myosotis does. Two already mean something there during a drag:
    /// ⌘ moves across volumes, and ⌥ copies. Claiming either would leave a
    /// duplicate behind every time the ring was used, so both are left alone
    /// and Actions moved to ⇧⌃.
    ///
    /// Letting go of the modifier while the wheel is open closes it and hands
    /// the drag back to the Finder — which is how you still move a file.
    static func ring(for flags: CGEventFlags) -> Ring? {
        let f = flags.intersection([.maskShift, .maskControl,
                                    .maskAlternate, .maskCommand])
        if f.contains(.maskCommand) || f.contains(.maskAlternate) { return nil }
        if f.contains(.maskShift), f.contains(.maskControl) { return .actions }
        if f.contains(.maskShift)   { return .convert }
        if f.contains(.maskControl) { return .tools }
        return nil
    }

    /// The live drag pasteboard. Only file URLs are of interest.
    static func draggedFileURLs() -> [URL] { fileURLs(on: NSPasteboard(name: .drag)) }

    static func fileURLs(on pb: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let objects = pb.readObjects(forClasses: [NSURL.self], options: options) else {
            return []
        }
        return objects.compactMap { $0 as? URL }
    }
}

/// Tells a file drag from every other press-and-move.
///
/// The files of the previous drag stay on the drag pasteboard, so what is on
/// it proves nothing: its count has to have moved since the button went down.
/// Moving a window or selecting text does not move it.
///
/// The count moves when the pasteboard is *cleared*, though, and the files are
/// written after that without moving it again. Looking once, on the change,
/// could fall in between, and the wheel then stayed shut for the whole drag.
struct FileDragDetector {
    /// How long after a change files may still turn up. Past it, the drag is
    /// of something else, and asking on every mouse move would be waste.
    static let patience: TimeInterval = 1

    private(set) var active = false
    private var count = 0
    private var changedAt: TimeInterval?

    mutating func press(count: Int) {
        self.count = count
        changedAt = nil
        active = false
    }

    mutating func end() { active = false }

    /// True exactly once, when the drag turns out to carry files.
    mutating func feed(count: Int, at time: TimeInterval, hasFiles: () -> Bool) -> Bool {
        guard !active else { return false }
        if count != self.count {
            self.count = count
            changedAt = time
        }
        guard let changedAt, time - changedAt <= Self.patience, hasFiles() else { return false }
        active = true
        return true
    }
}

/// Tells a shake from a drag that simply wanders.
///
/// A shake is the hand going back and forth, fast: a few reversals of the
/// horizontal direction, each after a real swing, all within a short window.
/// A slow drag that hesitates over a folder reverses too, but over seconds,
/// or by a few pixels -- neither counts.
struct ShakeDetector {
    /// How far the hand must travel one way before turning back counts.
    var swing: CGFloat = 36
    /// How many reversals make a shake: left, right, left is two.
    var reversalsNeeded = 3
    /// All of them within this many seconds.
    var window: TimeInterval = 0.8

    private var extreme: CGFloat?
    private var direction: CGFloat = 0
    private var reversals: [TimeInterval] = []
    private var fired = false

    mutating func reset() {
        extreme = nil
        direction = 0
        reversals = []
        fired = false
    }

    /// True exactly once, on the reversal that completes the shake.
    mutating func feed(x: CGFloat, at time: TimeInterval) -> Bool {
        guard !fired else { return false }
        guard let far = extreme else {
            extreme = x
            return false
        }
        let delta = x - far
        if direction == 0 {
            // The first stroke: wait until it is a real one.
            if abs(delta) >= swing { direction = delta > 0 ? 1 : -1; extreme = x }
            return false
        }
        if delta * direction > 0 {
            // Still going the same way: the stroke gets longer.
            extreme = x
            return false
        }
        guard abs(delta) >= swing else { return false }
        direction = -direction
        extreme = x
        reversals.append(time)
        reversals.removeAll { time - $0 > window }
        guard reversals.count >= reversalsNeeded else { return false }
        fired = true
        return true
    }
}

/// Top-level so it converts to a C function pointer (captures nothing).
private func myosotisTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon {
        let monitor = Unmanaged<DragMonitor>.fromOpaque(refcon).takeUnretainedValue()
        if monitor.handle(type: type, event: event) { return nil }
    }
    return Unmanaged.passUnretained(event)
}
