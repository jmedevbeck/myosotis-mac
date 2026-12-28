import AppKit
import QuartzCore

/// Owns the floating, non-activating panel that holds the wheel.
/// The panel never takes focus and ignores the mouse: every position comes from
/// the event tap, so the drag the user started keeps belonging to the Finder.
final class WheelController {

    /// How long the cursor must rest on a petal before its settings ring opens.
    private static let dwell: TimeInterval = 0.1

    /// The wheel blooms open; a ring swap re-blooms faster, because the user is
    /// already mid-drag and waiting.
    private static let openBloom: TimeInterval = 0.28
    private static let swapBloom: TimeInterval = 0.18
    private static let optionBloom: TimeInterval = 0.07

    private var panel: NSPanel?
    private var view: WheelView?
    private var dwellTimer: Timer?
    private var bloomTimer: Timer?
    private var optionTimer: Timer?
    private var petals: [Petal] = []
    private let estimator = SizeEstimator()

    private(set) var ring: Ring = .convert
    private(set) var selection = Selection.of([])
    private var kind: MediaKind { selection.kind }
    private(set) var isVisible = false

    // MARK: - Screen coordinates

    /// CGEvent gives top-left-origin coordinates; AppKit wants bottom-left.
    static func cocoaPoint(from cgPoint: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens
            .first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.main?.frame.height
            ?? 0
        return CGPoint(x: cgPoint.x, y: primaryHeight - cgPoint.y)
    }

    // MARK: - Showing

    func show(at cgPoint: CGPoint, urls: [URL], ring: Ring) {
        self.selection = Selection.of(urls)
        self.ring = ring
        let panel = ensurePanel()
        configureView(for: ring)
        reposition(panel, around: Self.cocoaPoint(from: cgPoint))
        panel.orderFrontRegardless()
        isVisible = true
        startBloom(Self.openBloom)
        update(at: cgPoint)
    }

    func change(ring newRing: Ring) {
        guard isVisible, newRing != ring else { return }
        ring = newRing
        collapse()
        configureView(for: newRing)
        startBloom(Self.swapBloom)
    }

    func update(at cgPoint: CGPoint) {
        guard isVisible, let view else { return }
        let local = localPoint(cgPoint)

        switch view.hit(at: local) {
        case .none:
            view.selected = nil
            view.selectedOption = nil
            collapse()

        case let .petal(index):
            view.selectedOption = nil
            if view.selected != index {
                view.selected = index
                if view.expanded != index { collapse() }
                scheduleDwell(on: index)
            } else if view.expanded == nil {
                // Still on the same petal: let the pending dwell run its course.
                scheduleDwellIfNeeded(on: index)
            }

        case let .option(slot):
            view.selectedOption = slot
            view.hubSelected = false
            cancelDwell()

        case .hub:
            view.selected = nil
            view.selectedOption = nil
            view.hubSelected = true
            cancelDwell()
        }
    }

    // MARK: - Keyboard

    /// The keyboard drives the same selection the mouse does, so what is
    /// highlighted is what fires -- there is no second notion of focus.
    ///
    /// The mouse is still held down throughout. Moving it again takes the
    /// selection back, which is what you want: the pointer is always right.
    /// The wheel read as a map rather than as a list.
    ///
    /// An arrow is a direction on screen. Against the selected petal it splits
    /// into two components: along the ring, and straight out of the wheel. The
    /// one that is not zero wins -- which means that on the bottom petal
    /// "right" moves to the petal that is to the right *on screen*, where the
    /// old next/previous mapping moved to the next index and so went left.
    ///
    /// Only an arrow with no component along the ring at all is radial, so the
    /// settings band is reachable by arrow from the petals that point straight
    /// up, down, left or right, and from the others with Space or Tab.
    func handle(key: DragMonitor.Key) {
        guard isVisible, let view, !petals.isEmpty else { return }

        switch key {
        case .commit, .cancel:
            // Both belong to the monitor, which knows about the drag.
            return
        case .options:
            if view.selectedOption != nil { leaveOptions() } else { enterOptions() }
            return
        case .up, .down, .left, .right:
            break
        }

        let direction = Self.vector(for: key)

        // On the heart, or nothing picked yet: the arrow points at a petal, so
        // take the one whose own direction out of the wheel matches it best.
        if view.selected == nil || view.hubSelected {
            view.hubSelected = false
            view.selectedOption = nil
            collapse()
            view.selected = aimed(at: direction, in: view)
            return
        }
        guard let selected = view.selected, selected < petals.count else { return }

        // Where we stand: a slot of the band, or the petal itself.
        let slot = view.selectedOption
        let options = petals[selected].options
        let standing: CGFloat
        if let slot, view.expanded == selected, !options.isEmpty {
            standing = view.angle(ofOption: slot, of: selected, count: options.count)
        } else {
            standing = view.angle(ofPetal: selected)
        }
        let inBand = slot != nil && view.expanded == selected && !options.isEmpty
        switch Self.move(for: key, atAngle: standing, inBand: inBand, in: view) {
        case .none:
            return

        case .along(let step):
            if let slot, view.expanded == selected, !options.isEmpty {
                // Inside the band, the ring to walk is the band itself.
                view.selectedOption = (slot + step + options.count) % options.count
                return
            }
            view.selectedOption = nil
            guard let next = neighbour(of: selected, step: step) else { return }
            if selected != next { collapse() }
            view.selected = next

        case .outward:
            enterOptions()

        case .inward:
            if view.selectedOption != nil {
                leaveOptions()
            } else if view.repeatLabel != nil {
                // Inward from a petal, with something to repeat: the heart.
                view.selectedOption = nil
                collapse()
                view.selected = nil
                view.hubSelected = true
            }
        }
    }

    /// What an arrow means for something sitting at `angle` on the dial.
    /// Pure geometry, so the self-test can check the rule itself rather than
    /// the state it happens to leave behind.
    enum Move: Equatable {
        /// One step along the ring: +1 clockwise on screen, -1 the other way.
        case along(Int)
        /// Straight out of the wheel, where the settings band is.
        case outward
        /// Straight in, towards the heart.
        case inward
    }

    static func move(for key: DragMonitor.Key, atAngle angle: CGFloat,
                     inBand: Bool, in view: WheelView) -> Move? {
        let direction = vector(for: key)
        guard direction != .zero else { return nil }
        let axes = view.axes(atAngle: angle)
        let along = direction.x * axes.clockwise.x + direction.y * axes.clockwise.y
        let outward = direction.x * axes.outward.x + direction.y * axes.outward.y
        // The slack is not cosmetic: where two components are the same number
        // on paper, cos and sin of the same angle still differ by an ulp, and a
        // bare comparison then sends the arrow the wrong way.
        let slack: CGFloat = 0.0001

        if inBand {
            // Already out in the band. Outward leads nowhere, so the arrow
            // pointing most back towards the centre is the way out, and the
            // others walk the band. "Most inward" rather than "inward beats
            // along", because a band slot rarely sits on an axis: on the top
            // petal's left-hand slot, no arrow was inward enough and the band
            // could not be left by arrow at all.
            let inward = -outward
            if inward >= max(abs(along), abs(outward)) - slack { return .inward }
            guard abs(along) > slack else { return .inward }
            return .along(along > 0 ? 1 : -1)
        }

        // A hair's breadth, not zero: these come out of sin and cos, so an
        // arrow that is exactly radial lands on 1e-17 rather than on 0.
        guard abs(along) > slack else { return outward > 0 ? .outward : .inward }

        // Outward wins ties. On an eight-petal wheel a petal on the diagonal
        // has every arrow at 45 degrees, so both components are equal: with
        // rotation winning instead, the settings band could not be reached by
        // any arrow at all, which is exactly what it did. Ties go outward, and
        // the two remaining arrows still cover both ways round the ring.
        if outward >= abs(along) - slack { return .outward }
        return .along(along > 0 ? 1 : -1)
    }

    private static func vector(for key: DragMonitor.Key) -> CGPoint {
        switch key {
        case .up:    return CGPoint(x: 0, y: 1)
        case .down:  return CGPoint(x: 0, y: -1)
        case .left:  return CGPoint(x: -1, y: 0)
        case .right: return CGPoint(x: 1, y: 0)
        default:     return .zero
        }
    }

    /// The enabled petal pointing closest to `direction`.
    private func aimed(at direction: CGPoint, in view: WheelView) -> Int? {
        var best: Int?
        var bestScore = -CGFloat.infinity
        for index in petals.indices where petals[index].enabled {
            let axes = view.axes(atAngle: view.angle(ofPetal: index))
            let score = direction.x * axes.outward.x + direction.y * axes.outward.y
            if score > bestScore { bestScore = score; best = index }
        }
        return best
    }

    private func enterOptions() {
        guard let view, let index = view.selected, index < petals.count,
              !petals[index].options.isEmpty else { return }
        guard view.selectedOption == nil else { return }
        cancelDwell()
        view.expanded = index
        view.selectedOption = 0
        startOptionBloom()
    }

    private func leaveOptions() {
        guard let view, view.selectedOption != nil else { return }
        view.selectedOption = nil
        collapse()
    }

    private func neighbour(of current: Int?, step: Int) -> Int? {
        let count = petals.count
        guard count > 0 else { return nil }
        // No selection yet: the first arrow lands on the top petal.
        guard let current else {
            return petals.indices.first { petals[$0].enabled } ?? nil
        }
        for hop in 1...count {
            let candidate = (current + step * hop + count * count) % count
            if petals[candidate].enabled { return candidate }
        }
        return nil
    }

    /// What the keyboard would fire: the highlighted setting, or the
    /// highlighted petal's default, or the heart's repeat.
    func commitSelection() -> Petal? {
        guard isVisible, let view else { return nil }
        let index = view.selected
        let slot = view.selectedOption
        let expanded = view.expanded
        let onHub = view.hubSelected
        hide()

        if onHub { return LastActions.petal(for: kind) }

        if let slot, let expanded, expanded < petals.count {
            let petal = petals[expanded]
            guard slot < petal.options.count else { return petal }
            let option = petal.options[slot]
            let label = "\(petal.label) \(option.label)"
            LastActions.record(ring: ring, kind: kind, index: expanded,
                               option: slot, label: label)
            return Petal(label: label, sub: nil, action: option.action)
        }
        guard let index, index < petals.count else { return nil }
        LastActions.record(ring: ring, kind: kind, index: index,
                           option: nil, label: petals[index].label)
        return petals[index]
    }

    /// Returns what the mouse was released on: an option if one was picked,
    /// otherwise the petal's own default.
    func commit(at cgPoint: CGPoint) -> Petal? {
        guard isVisible, let view else { return nil }
        let hit = view.hit(at: localPoint(cgPoint))
        let expanded = view.expanded
        hide()

        switch hit {
        case .none:
            return nil

        case .hub:
            // Repeated, so not recorded again: it is already the last action.
            return LastActions.petal(for: kind)

        case let .petal(index):
            guard index < petals.count else { return nil }
            LastActions.record(ring: ring, kind: kind, index: index,
                               option: nil, label: petals[index].label)
            return petals[index]

        case let .option(slot):
            guard let expanded, expanded < petals.count else { return nil }
            let petal = petals[expanded]
            guard slot < petal.options.count else { return petal }
            let option = petal.options[slot]
            let label = "\(petal.label) \(option.label)"
            LastActions.record(ring: ring, kind: kind, index: expanded,
                               option: slot, label: label)
            return Petal(label: label, sub: nil, action: option.action)
        }
    }

    func hide() {
        cancelDwell()
        stopBloom()
        estimator.cancel()
        isVisible = false
        view?.selected = nil
        view?.selectedOption = nil
        view?.hubSelected = false
        view?.expanded = nil
        panel?.orderOut(nil)
    }

    // MARK: - Dwell

    private func scheduleDwell(on index: Int) {
        cancelDwell()
        guard index < petals.count, !petals[index].options.isEmpty else { return }
        dwellTimer = Timer.scheduledTimer(withTimeInterval: Self.dwell, repeats: false) {
            [weak self] _ in
            guard let self, self.isVisible, let view = self.view else { return }
            guard view.selected == index else { return }
            view.expanded = index
            self.dwellTimer = nil
            self.startOptionBloom()
            self.estimateOptions(of: index)
        }
    }

    private func scheduleDwellIfNeeded(on index: Int) {
        guard dwellTimer == nil else { return }
        scheduleDwell(on: index)
    }

    private func estimateOptions(of index: Int) {
        guard let view, index < petals.count else { return }
        let petal = petals[index]
        guard !petal.options.isEmpty else { return }
        let variants = petal.options.map {
            Petal(label: $0.label, sub: nil, action: $0.action, enabled: petal.enabled)
        }
        view.clearOptionEstimates()
        estimator.estimate(variants, urls: selection.targets(for: petal)) { [weak view] slot, text in
            view?.setOptionEstimate(text, at: slot)
        }
    }

    private func cancelDwell() {
        dwellTimer?.invalidate()
        dwellTimer = nil
    }

    private func collapse() {
        cancelDwell()
        optionTimer?.invalidate()
        optionTimer = nil
        view?.expanded = nil
        view?.selectedOption = nil
    }

    // MARK: - The bloom

    /// Hand-driven rather than Core Animation: the wheel is one custom-drawn
    /// view, so a single progress value is cheaper than layers, and it has to
    /// keep ticking while another app owns the drag.
    private func startBloom(_ duration: TimeInterval) {
        guard let view else { return }
        bloomTimer?.invalidate()
        view.bloom = 0
        view.optionBloom = 1
        let start = CACurrentMediaTime()
        bloomTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) {
            [weak self] timer in
            guard let self, let view = self.view, self.isVisible else {
                timer.invalidate()
                return
            }
            let progress = (CACurrentMediaTime() - start) / duration
            if progress >= 1 {
                view.bloom = 1
                timer.invalidate()
                self.bloomTimer = nil
            } else {
                view.bloom = CGFloat(progress)
            }
        }
        RunLoop.main.add(bloomTimer!, forMode: .common)
    }

    private func startOptionBloom() {
        guard let view else { return }
        optionTimer?.invalidate()
        view.optionBloom = 0
        let start = CACurrentMediaTime()
        optionTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) {
            [weak self] timer in
            guard let self, let view = self.view, self.isVisible else {
                timer.invalidate()
                return
            }
            let progress = (CACurrentMediaTime() - start) / Self.optionBloom
            if progress >= 1 {
                view.optionBloom = 1
                timer.invalidate()
                self.optionTimer = nil
            } else {
                view.optionBloom = CGFloat(progress)
            }
        }
        RunLoop.main.add(optionTimer!, forMode: .common)
    }

    private func stopBloom() {
        bloomTimer?.invalidate()
        bloomTimer = nil
        optionTimer?.invalidate()
        optionTimer = nil
    }

    /// Called when the theme is changed from the menu bar.
    func refreshTheme() {
        view?.theme = ThemeStore.theme
        view?.corners = ThemeStore.corners
    }

    // MARK: - Internals

    private func localPoint(_ cgPoint: CGPoint) -> CGPoint {
        guard let panel else { return .zero }
        let p = Self.cocoaPoint(from: cgPoint)
        return CGPoint(x: p.x - panel.frame.minX, y: p.y - panel.frame.minY)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let (panel, view) = Self.makePanel()
        self.panel = panel
        self.view = view
        return panel
    }

    /// The wheel's window.
    ///
    /// It used to let the mouse through. The Finder's drag goes on underneath
    /// the wheel until the release, so everything behind it kept reacting: a
    /// folder sprang open under a petal, a sidebar item or a back button took
    /// you elsewhere. Now the window takes the drag itself and refuses it, so
    /// nothing behind the wheel sees the file while it is up. Hidden, it is
    /// ordered out, and the Finder has its drag back.
    static func makePanel() -> (NSPanel, WheelView) {
        let size = WheelView.diameter
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: size, height: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        // Not quite clear: a pixel with no alpha at all is looked through, by
        // drags as by clicks. This one cannot be seen.
        panel.backgroundColor = NSColor(white: 0, alpha: 0.004)
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary,
                                    .fullScreenAuxiliary, .ignoresCycle]

        let view = WheelView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.wantsLayer = true
        view.registerForDraggedTypes(WheelView.shieldedTypes)
        panel.contentView = view
        return (panel, view)
    }

    private func configureView(for ring: Ring) {
        guard let view else { return }
        petals = ring.petals(for: kind)
        view.theme = ThemeStore.theme
        view.corners = ThemeStore.corners
        view.petals = petals
        // Nothing to convert in it: whatever the key, these are the actions.
        let title = kind == .other ? Ring.actions.title : ring.title
        view.ringTitle = "\(title) · \(kind.label)"
        view.caption = caption()
        view.repeatLabel = LastActions.label(for: kind)
        view.hubSelected = false
        view.selected = nil
        view.selectedOption = nil
        view.expanded = nil
        view.clearEstimates()
        estimator.estimate(petals, urls: worked) { [weak view] index, text in
            view?.setEstimate(text, at: index)
        }
    }

    /// What the petals on show would work on: the actions take what was
    /// dragged, the other two rings the files they can read.
    private var worked: [URL] {
        ring == .actions ? selection.original : selection.files
    }

    private func caption() -> String {
        let urls = worked
        if kind == .sequence, urls.count == 1,
           let sequence = FrameSequence.detect(from: urls) {
            return "\(sequence.pattern) · \(sequence.count)"
        }
        let name: String
        if ring != .actions, selection.leftAside > 0 {
            name = L("%d of %d files", urls.count, urls.count + selection.leftAside)
        } else {
            name = urls.count == 1 ? urls[0].lastPathComponent : L("%d files", urls.count)
        }
        guard let size = SizeEstimator.sourceSize(urls) else { return name }
        return "\(name) · \(size)"
    }

    /// Centre the wheel on the cursor, nudged back inside the screen it is on.
    private func reposition(_ panel: NSPanel, around point: CGPoint) {
        let size = WheelView.diameter
        var origin = CGPoint(x: point.x - size / 2, y: point.y - size / 2)
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX - 90), visible.maxX - size + 90)
            origin.y = min(max(origin.y, visible.minY - 90), visible.maxY - size + 90)
        }
        panel.setFrameOrigin(origin)
    }
}
