import AppKit

/// The radial menu. Drawn by hand: no dialog boxes, no stock controls.
///
/// Petals are annular sectors — slices of a pie — but each straight side is
/// pushed sideways by a constant *distance* rather than trimmed by a constant
/// *angle*. That is the whole difference: a constant angle leaves a wedge-shaped
/// gap that fans out toward the rim, while a constant distance leaves two
/// parallel edges and a channel of one width from the hub to the tip.
///
/// Hit testing works by angle over the whole slice, so however the petals are
/// drawn, the target under the mouse never changes.
final class WheelView: NSView {

    enum Hit: Equatable {
        case none
        case petal(Int)
        case option(Int)
        /// The heart, which repeats the last action -- offered only when there
        /// is one to repeat for this kind of file.
        case hub
    }

    static let diameter: CGFloat = 560

    // MARK: - Geometry

    private let innerRadius: CGFloat = 62
    private let outerRadius: CGFloat = 178
    private let petalReach: CGFloat = 186
    private static let optionRadii: (inner: CGFloat, outer: CGFloat) = (192, 252)
    private let optionInner: CGFloat = WheelView.optionRadii.inner
    private let optionOuter: CGFloat = WheelView.optionRadii.outer
    private let optionReach: CGFloat = 276

    /// Half the channel between two neighbours, as a perpendicular distance.
    /// The channel itself is twice this, at every radius.
    private let channelInset: CGFloat = 4.5

    /// The heart rests on a circle one channel-half inside the petals, so the
    /// ring of air around it is the same width as the gaps between petals.
    ///
    /// It used to be a disc of exactly `innerRadius`, drawn last: its fill and
    /// its stroke landed on the petals' own inner edge and cut their outline.
    /// The radius is the whole fix -- the shape stays a plain circle.
    var heartRadius: CGFloat { innerRadius - channelInset }

    /// The air between the heart's outline and the petals' inner edge.
    /// Positive means no petal outline is painted over.
    var heartClearance: CGFloat { innerRadius - heartRadius }

    /// Exposed so the self-test can aim at the live geometry instead of
    /// hard-coded radii that drift the moment the wheel is retuned.
    struct Metrics {
        let inner: CGFloat
        let outer: CGFloat
        let optionInner: CGFloat
        let optionOuter: CGFloat
        let step: CGFloat
    }

    /// The width an option's text gets before it is cut in the middle. Static
    /// so the self-test can hold every option of every ring against it.
    static func optionTextWidth(petals: Int, options: Int) -> CGFloat {
        guard petals > 0, options > 0 else { return 30 }
        let slice = (2 * .pi) / CGFloat(petals) / CGFloat(options)
        let labelRadius = (optionRadii.inner + optionRadii.outer) / 2
        return max(slice * labelRadius - 12, 30)
    }

    var metrics: Metrics {
        Metrics(inner: innerRadius, outer: outerRadius,
                optionInner: optionInner, optionOuter: optionOuter, step: step)
    }

    /// The gap between two neighbouring petals' facing edges, measured at a
    /// given radius. Constant by construction — and checked by the self-test,
    /// because that is exactly what the old constant-angle version got wrong.
    func channelWidth(atRadius radius: CGFloat) -> CGFloat {
        guard radius > channelInset else { return 0 }
        return 2 * radius * sin(asin(channelInset / radius))
    }

    // MARK: - Content

    var petals: [Petal] = [] { didSet { needsDisplay = true } }
    var ringTitle: String = "" { didSet { needsDisplay = true } }
    var caption: String = "" { didSet { needsDisplay = true } }
    var selected: Int? { didSet { if oldValue != selected { needsDisplay = true } } }

    /// What releasing on the heart would do again, or nil when the heart is
    /// inert and releasing on it just closes the wheel.
    var repeatLabel: String? { didSet { needsDisplay = true } }
    var hubSelected: Bool = false {
        didSet { if oldValue != hubSelected { needsDisplay = true } }
    }

    var theme: Theme = ThemeStore.theme { didSet { needsDisplay = true } }
    var corners: CornerStyle = ThemeStore.corners { didSet { needsDisplay = true } }

    /// Which petal has its settings ring open, if any.
    var expanded: Int? { didSet { if oldValue != expanded { needsDisplay = true } } }
    var selectedOption: Int? { didSet { if oldValue != selectedOption { needsDisplay = true } } }

    /// 0 = closed, 1 = fully open. Drives the three-stage bloom.
    var bloom: CGFloat = 1 { didSet { needsDisplay = true } }
    /// The settings ring blooms on its own, so opening it never restarts the wheel.
    var optionBloom: CGFloat = 1 { didSet { needsDisplay = true } }

    /// Expected output size per petal, and per option of the open petal.
    /// Filled in asynchronously, so a missing entry just means "not yet".
    private var estimates: [Int: String] = [:]
    private var optionEstimates: [Int: String] = [:]

    func setEstimate(_ text: String, at index: Int) {
        estimates[index] = text
        needsDisplay = true
    }

    func setOptionEstimate(_ text: String, at index: Int) {
        optionEstimates[index] = text
        needsDisplay = true
    }

    func clearEstimates() {
        estimates = [:]
        optionEstimates = [:]
        needsDisplay = true
    }

    func clearOptionEstimates() {
        optionEstimates = [:]
        needsDisplay = true
    }

    override var isFlipped: Bool { false }

    // MARK: Drag shield

    /// Everything a drag from the Finder or another app may carry.
    static let shieldedTypes: [NSPasteboard.PasteboardType] = [
        .fileURL, .URL, .string, .tiff, .png, .pdf, .rtf, .html,
        NSPasteboard.PasteboardType("NSFilenamesPboardType"),
    ]

    /// Over the wheel the drag is ours, and nothing is accepted: the choice
    /// is made by the petal under the cursor and the release the tap catches.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { false }

    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    private var step: CGFloat { petals.isEmpty ? 0 : (2 * .pi) / CGFloat(petals.count) }

    private var expandedOptions: [PetalOption] {
        guard let expanded, expanded < petals.count else { return [] }
        return petals[expanded].options
    }

    private func midAngle(_ index: Int) -> CGFloat {
        (CGFloat.pi / 2) - CGFloat(index) * step
    }

    // MARK: - Geometry, for the keyboard

    /// Where a petal sits on the dial, in radians, 0 being to the right and
    /// angles growing counter-clockwise -- so petal 0 is at pi/2 and the rest
    /// run clockwise, which is what the hit test already assumes.
    ///
    /// Exposed because keyboard navigation has to follow the layout, not the
    /// order: on the bottom petal, "right" and "next index" point opposite ways.
    func angle(ofPetal index: Int) -> CGFloat { midAngle(index) }

    /// Same, for one slot of the settings band. `count` is how many slots the
    /// band holds, which the controller knows from the petal.
    func angle(ofOption slot: Int, of petal: Int, count: Int) -> CGFloat {
        guard count > 0 else { return midAngle(petal) }
        let delta = step * ((CGFloat(slot) + 0.5) / CGFloat(count)) - step / 2
        return midAngle(petal) - delta
    }

    /// The direction a petal points away from the centre, as a unit vector,
    /// and the direction along the ring towards the *next* petal.
    func axes(atAngle angle: CGFloat) -> (outward: CGPoint, clockwise: CGPoint) {
        (CGPoint(x: cos(angle), y: sin(angle)),
         CGPoint(x: sin(angle), y: -cos(angle)))
    }

    private func point(_ angle: CGFloat, _ radius: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    // MARK: - Hit testing

    func hit(at point: CGPoint) -> Hit {
        guard !petals.isEmpty else { return .none }
        let dx = point.x - center.x
        let dy = point.y - center.y
        let radius = (dx * dx + dy * dy).squareRoot()
        // Inside the heart. With something to repeat it is a target; without,
        // it stays what it always was -- the way to close the wheel.
        guard radius > innerRadius else {
            return repeatLabel == nil ? .none : .hub
        }

        let angle = atan2(dy, dx)
        let index = petalIndex(for: angle)

        // Out in the settings band, over the petal that owns it.
        let options = expandedOptions
        if let expanded, expanded == index, !options.isEmpty,
           radius > optionInner, radius <= optionReach {
            let slot = optionIndex(for: angle, of: index, count: options.count)
            return .option(slot)
        }

        guard radius <= (expanded == index && !options.isEmpty ? optionReach : petalReach) else {
            return .none
        }
        return petals[index].enabled ? .petal(index) : .none
    }

    /// Petal 0 sits at the top, the rest run clockwise.
    private func petalIndex(for angle: CGFloat) -> Int {
        var t = (CGFloat.pi / 2) - angle + step / 2
        while t < 0 { t += 2 * .pi }
        while t >= 2 * .pi { t -= 2 * .pi }
        return Int(t / step) % petals.count
    }

    private func optionIndex(for angle: CGFloat, of petal: Int, count: Int) -> Int {
        let mid = midAngle(petal)
        var delta = mid - angle
        while delta < -CGFloat.pi { delta += 2 * .pi }
        while delta > CGFloat.pi { delta -= 2 * .pi }
        // delta runs from -step/2 (counter-clockwise edge) to +step/2.
        let fraction = (delta + step / 2) / step
        let slot = Int(fraction * CGFloat(count))
        return min(max(slot, 0), count - 1)
    }

    // MARK: - The bloom

    /// Stage one: the heart opens. Stage two: each petal unfurls outward, one
    /// after the next, clockwise from the top. Stage three: the labels arrive.
    private enum Stage {
        static let hubEnd: CGFloat = 0.22
        static let petalStart: CGFloat = 0.16
        static let petalSpan: CGFloat = 0.42
        static let stagger: CGFloat = 0.055
        static let textDelay: CGFloat = 0.26
        static let textSpan: CGFloat = 0.22
    }

    private func clamp(_ value: CGFloat) -> CGFloat { min(max(value, 0), 1) }

    private var hubProgress: CGFloat {
        easeOutBack(clamp(bloom / Stage.hubEnd))
    }

    private func petalProgress(_ index: Int) -> CGFloat {
        let start = Stage.petalStart + CGFloat(index) * Stage.stagger
        return easeOutCubic(clamp((bloom - start) / Stage.petalSpan))
    }

    private func textProgress(_ index: Int) -> CGFloat {
        let start = Stage.petalStart + CGFloat(index) * Stage.stagger + Stage.textDelay
        return clamp((bloom - start) / Stage.textSpan)
    }

    private func easeOutCubic(_ t: CGFloat) -> CGFloat {
        1 - pow(1 - t, 3)
    }

    /// Overshoots a little, so the heart lands rather than stops.
    private func easeOutBack(_ t: CGFloat) -> CGFloat {
        let c: CGFloat = 1.70158
        let u = t - 1
        return 1 + (c + 1) * u * u * u + c * u * u
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard !petals.isEmpty else { return }

        drawOuterHalo()

        for (i, petal) in petals.enumerated() {
            let progress = petalProgress(i)
            guard progress > 0.001 else { continue }
            drawPetal(petal, at: i, progress: progress)
        }

        drawOptionRing()
        drawHeartShadow()
        drawHub()
    }

    /// Deux ombres, pas une par pétale : celle-là coûtait trop cher par
    /// image sur un écran Retina.
    ///
    /// - un halo sombre, sans décalage, comme l'île de DevIsland, autour de
    ///   toute la rosace (et dans ses couloirs). Dessiné AVANT les pétales,
    ///   il ne les assombrit pas ;
    /// - l'ombre du cœur, dessinée APRÈS : elle part du centre et déborde
    ///   sur le pied des pétales, ce qui les détache du cœur et entre elles.
    private func haloShapes() -> (shapes: [NSBezierPath], opened: CGFloat) {
        var shapes: [NSBezierPath] = []
        var opened: CGFloat = 0
        for index in petals.indices {
            let progress = petalProgress(index)
            guard progress > 0.001 else { continue }
            shapes.append(petalPath(index, progress: progress))
            opened = max(opened, progress)
        }
        if let expanded, optionBloom > 0.001 {
            shapes += optionPaths(of: expanded)
        }
        if let hub = hubPath() { shapes.append(hub) }
        return (shapes, opened)
    }

    private func hubPath() -> NSBezierPath? {
        let radius = heartRadius * hubProgress
        guard radius > 1 else { return nil }
        return NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                           width: radius * 2, height: radius * 2))
    }

    /// Le flou d'une ombre CoreGraphics se compte en pixels de l'écran, pas
    /// en points : sur un écran Retina il sortait deux fois plus serré qu'à
    /// l'essai. Ramené en points ici.
    private func deviceBlur(_ points: CGFloat, in context: CGContext) -> CGFloat {
        let scale = context.convertToDeviceSpace(CGSize(width: 1, height: 0)).width
        return points * max(abs(scale), 1)
    }

    /// Projette l'ombre des formes données, puis les efface : il ne reste que
    /// ce qui tombe autour.
    private func castShadow(of shapes: [NSBezierPath], blur: CGFloat, strength: CGFloat,
                            in context: CGContext) {
        guard !shapes.isEmpty, strength > 0.001 else { return }
        let reach = blur * 1.6
        let area = shapes.reduce(NSRect.null) { $0.union($1.bounds) }
            .insetBy(dx: -reach, dy: -reach)
        context.saveGState()
        context.beginTransparencyLayer(in: area, auxiliaryInfo: nil)

        context.saveGState()
        context.setShadow(offset: .zero, blur: deviceBlur(blur, in: context),
                          color: NSColor.black.withAlphaComponent(strength).cgColor)
        context.beginTransparencyLayer(in: area, auxiliaryInfo: nil)
        NSColor.black.setFill()
        shapes.forEach { $0.fill() }
        context.endTransparencyLayer()
        context.restoreGState()

        context.setBlendMode(.clear)
        shapes.forEach { $0.fill() }

        context.endTransparencyLayer()
        context.restoreGState()
    }

    private func drawOuterHalo() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let (shapes, opened) = haloShapes()
        castShadow(of: shapes, blur: Self.haloBlur, strength: Self.haloStrength * opened,
                   in: context)
    }

    private func drawHeartShadow() {
        guard let context = NSGraphicsContext.current?.cgContext, let hub = hubPath()
        else { return }
        castShadow(of: [hub], blur: Self.heartBlur, strength: Self.heartStrength * hubProgress,
                   in: context)
    }

    static let haloBlur: CGFloat = 28
    static let haloStrength: CGFloat = 0.85
    static let heartBlur: CGFloat = 22
    static let heartStrength: CGFloat = 0.9

    private func petalPath(_ index: Int, progress: CGFloat) -> NSBezierPath {
        let outer = innerRadius + (outerRadius - innerRadius) * progress
        let half = (step / 2) * (0.55 + 0.45 * progress)
        let twist = (1 - progress) * 0.12
        return sectorPath(mid: midAngle(index) - twist, half: half,
                          inner: innerRadius, outer: outer,
                          corner: corners.petalCorner)
    }

    private func optionPaths(of expanded: Int) -> [NSBezierPath] {
        let options = expandedOptions
        guard !options.isEmpty else { return [] }
        let mid = midAngle(expanded)
        let start = mid - step / 2
        let slice = step / CGFloat(options.count)
        let depth = (optionOuter - optionInner) * (0.55 + 0.45 * optionBloom)
        return options.indices.map { i in
            let high = start + CGFloat(options.count - i) * slice
            let low = start + CGFloat(options.count - i - 1) * slice
            return sectorPath(mid: (low + high) / 2, half: slice / 2,
                              inner: optionInner, outer: optionInner + depth,
                              corner: corners.tileCorner)
        }
    }

    private func drawPetal(_ petal: Petal, at index: Int, progress: CGFloat) {
        let isSelected = (selected == index && selectedOption == nil)
        let paint: Paint
        if !petal.enabled {
            paint = theme.off
        } else if isSelected || expanded == index {
            paint = theme.open
        } else {
            paint = theme.petal(index, petals.count)
        }

        // Unfurling: the slice grows outward, opens up from 55% of its angle,
        // and twists the last few degrees into place. All three land exactly on
        // the resting shape.
        let outer = innerRadius + (outerRadius - innerRadius) * progress
        let half = (step / 2) * (0.55 + 0.45 * progress)
        let twist = (1 - progress) * 0.12
        let mid = midAngle(index) - twist

        let path = sectorPath(mid: mid, half: half,
                              inner: innerRadius, outer: outer,
                              corner: corners.petalCorner)

        paint.fill.withAlphaComponent(paint.fill.alphaComponent * progress).setFill()
        path.fill()
        if theme.strokeWidth > 0 {
            paint.stroke.withAlphaComponent(paint.stroke.alphaComponent * progress).setStroke()
            path.lineWidth = theme.strokeWidth
            path.stroke()
        }

        let text = textProgress(index)
        guard text > 0.001 else { return }

        let labelRadius = (innerRadius + outerRadius) / 2
        var lines: [Line] = [Line(petal.label, 13, .semibold, paint.label, text)]
        if let sub = petal.sub {
            lines.append(Line(sub, 10, .regular, paint.sub, text))
        }
        if let estimate = estimates[index] {
            lines.append(Line(estimate, 11, .medium, paint.size, text))
        }
        draw(lines: lines, centeredAt: point(mid, labelRadius), maxWidth: 96)

        // A dot on petals that have a settings ring waiting to be opened.
        if !petal.options.isEmpty, expanded != index, paint.dot != .clear {
            let tip = point(mid, outerRadius - 8)
            paint.dot.withAlphaComponent(paint.dot.alphaComponent * text).setFill()
            NSBezierPath(ovalIn: NSRect(x: tip.x - 2.5, y: tip.y - 2.5,
                                        width: 5, height: 5)).fill()
        }
    }

    /// Settings subdivide their own petal's slice, out past its rim, with the
    /// same constant-width channel between them.
    private func drawOptionRing() {
        guard let expanded else { return }
        let options = expandedOptions
        guard !options.isEmpty, optionBloom > 0.001 else { return }

        let mid = midAngle(expanded)
        let start = mid - step / 2
        let slice = step / CGFloat(options.count)
        let depth = (optionOuter - optionInner) * (0.55 + 0.45 * optionBloom)

        for (i, option) in options.enumerated() {
            let isSelected = (selectedOption == i)
            let paint = isSelected ? theme.optionOn : theme.option
            // Slot 0 is the counter-clockwise end, matching optionIndex().
            let high = start + CGFloat(options.count - i) * slice
            let low = start + CGFloat(options.count - i - 1) * slice
            let tileMid = (low + high) / 2

            let path = sectorPath(mid: tileMid, half: slice / 2,
                                  inner: optionInner, outer: optionInner + depth,
                                  corner: corners.tileCorner)

            paint.fill.withAlphaComponent(paint.fill.alphaComponent * optionBloom).setFill()
            path.fill()
            if theme.strokeWidth > 0 {
                paint.stroke.withAlphaComponent(paint.stroke.alphaComponent * optionBloom)
                    .setStroke()
                path.lineWidth = theme.strokeWidth
                path.stroke()
            }

            let labelRadius = (optionInner + optionOuter) / 2
            var lines: [Line] = [Line(option.label, 12, .medium, paint.label, optionBloom)]
            if let meaning = option.sub {
                lines.append(Line(meaning, 10, .regular, paint.size, optionBloom))
            }
            if let estimate = optionEstimates[i] {
                lines.append(Line(estimate, 10, .regular, paint.size, optionBloom))
            }
            draw(lines: lines, centeredAt: point(tileMid, labelRadius),
                 maxWidth: Self.optionTextWidth(petals: petals.count, options: options.count))
        }
    }

    private func drawHub() {
        let radius = heartRadius * hubProgress
        guard radius > 1 else { return }
        let hub = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                              width: radius * 2, height: radius * 2))
        // A heart that can be released on lights up like a petal would.
        if hubSelected, repeatLabel != nil {
            theme.open.fill.setFill()
        } else {
            theme.hub.fill.setFill()
        }
        hub.fill()
        if hubSelected, repeatLabel != nil {
            theme.open.stroke.setStroke()
            hub.lineWidth = max(theme.strokeWidth, 2)
        } else {
            theme.hub.stroke.setStroke()
            hub.lineWidth = 1
        }
        hub.stroke()

        // The heart's text waits for the heart to finish opening.
        let alpha = clamp((bloom - Stage.hubEnd) / 0.14)
        guard alpha > 0.001 else { return }

        // Three lines fit only by moving the other two apart first.
        let shift: CGFloat = repeatLabel == nil ? 0 : 8
        let title = hubSelected && repeatLabel != nil ? theme.open.label : theme.hub.title
        let sub = hubSelected && repeatLabel != nil ? theme.open.sub : theme.hub.caption
        draw(text: ringTitle, size: 12, weight: .semibold,
             color: title.withAlphaComponent(title.alphaComponent * alpha),
             centeredAt: CGPoint(x: center.x, y: center.y + 8 + shift),
             maxWidth: (innerRadius - channelInset) * 1.8)
        draw(text: caption, size: 10, weight: .regular,
             color: sub.withAlphaComponent(sub.alphaComponent * alpha),
             centeredAt: CGPoint(x: center.x, y: center.y - 10 + shift),
             maxWidth: (innerRadius - channelInset) * 1.8)
        if let repeatLabel {
            draw(text: "\u{21BA} \(repeatLabel)", size: 10, weight: .medium,
                 color: title.withAlphaComponent(title.alphaComponent * alpha * 0.9),
                 centeredAt: CGPoint(x: center.x, y: center.y - 26 + shift),
                 maxWidth: (innerRadius - channelInset) * 1.8)
        }
    }

    // MARK: - Shapes

    /// An annular sector whose two straight sides are offset from their boundary
    /// ray by `channelInset`, measured perpendicular to the ray. Because the
    /// offset is a distance, the angular trim is wider near the hub than at the
    /// rim — which is precisely what keeps the channel one width throughout.
    ///
    /// `corner` rounds all four corners; 0 leaves them square.
    private func sectorPath(mid: CGFloat, half: CGFloat,
                            inner: CGFloat, outer: CGFloat,
                            corner: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        guard outer > inner, inner > channelInset else { return path }

        let trimInner = asin(min(channelInset / inner, 0.99))
        let trimOuter = asin(min(channelInset / outer, 0.99))
        let a1Inner = mid - half + trimInner
        let a1Outer = mid - half + trimOuter
        let a2Inner = mid + half - trimInner
        let a2Outer = mid + half - trimOuter
        guard a2Inner > a1Inner, a2Outer > a1Outer else { return path }

        let p1 = point(a1Inner, inner)      // first side, hub end
        let p2 = point(a1Outer, outer)      // first side, rim end
        let p3 = point(a2Outer, outer)
        let p4 = point(a2Inner, inner)

        let sideLength = (outer * outer - channelInset * channelInset).squareRoot()
            - (inner * inner - channelInset * channelInset).squareRoot()
        let radius = min(corner,
                         sideLength / 2,
                         (a2Inner - a1Inner) * inner / 2,
                         (a2Outer - a1Outer) * outer / 2)

        let along1 = unit(from: p1, to: p2)
        let along2 = unit(from: p3, to: p4)

        let start = shift(p1, by: along1, radius)
        let beforeRim = shift(p2, by: along1, -radius)
        let rimStart = point(a1Outer + radius / outer, outer)
        let afterRim = shift(p3, by: along2, radius)
        let beforeHub = shift(p4, by: along2, -radius)
        let hubStart = point(a2Inner - radius / inner, inner)

        path.move(to: start)
        path.line(to: beforeRim)
        quad(path, to: rimStart, control: p2)
        path.appendArc(withCenter: center, radius: outer,
                       startAngle: (a1Outer + radius / outer) * 180 / .pi,
                       endAngle: (a2Outer - radius / outer) * 180 / .pi,
                       clockwise: false)
        quad(path, to: afterRim, control: p3)
        path.line(to: beforeHub)
        quad(path, to: hubStart, control: p4)
        path.appendArc(withCenter: center, radius: inner,
                       startAngle: (a2Inner - radius / inner) * 180 / .pi,
                       endAngle: (a1Inner + radius / inner) * 180 / .pi,
                       clockwise: true)
        quad(path, to: start, control: p1)
        path.close()
        return path
    }

    private func unit(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0.0001 else { return CGPoint(x: 0, y: 0) }
        return CGPoint(x: dx / length, y: dy / length)
    }

    private func shift(_ p: CGPoint, by direction: CGPoint, _ distance: CGFloat) -> CGPoint {
        CGPoint(x: p.x + direction.x * distance, y: p.y + direction.y * distance)
    }

    /// A quadratic curve, written as the exactly equivalent cubic: NSBezierPath
    /// only gained a quadratic of its own after this app's minimum macOS.
    private func quad(_ path: NSBezierPath, to end: CGPoint, control c: CGPoint) {
        let from = path.currentPoint
        let c1 = CGPoint(x: from.x + 2.0 / 3 * (c.x - from.x),
                         y: from.y + 2.0 / 3 * (c.y - from.y))
        let c2 = CGPoint(x: end.x + 2.0 / 3 * (c.x - end.x),
                         y: end.y + 2.0 / 3 * (c.y - end.y))
        path.curve(to: end, controlPoint1: c1, controlPoint2: c2)
    }

    // MARK: - Text

    private struct Line {
        let text: String
        let size: CGFloat
        let weight: NSFont.Weight
        let color: NSColor

        init(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight,
             _ color: NSColor, _ alpha: CGFloat) {
            self.text = text
            self.size = size
            self.weight = weight
            self.color = color.withAlphaComponent(color.alphaComponent * alpha)
        }
    }

    /// Stacks one to three lines around a point, so a petal reads the same
    /// whether or not its size estimate has arrived yet.
    private func draw(lines: [Line], centeredAt point: CGPoint, maxWidth: CGFloat) {
        let heights = lines.map { $0.size + 3 }
        let total = heights.reduce(0, +)
        var y = point.y + total / 2
        for (line, height) in zip(lines, heights) {
            y -= height
            draw(text: line.text, size: line.size, weight: line.weight,
                 color: line.color,
                 centeredAt: CGPoint(x: point.x, y: y + height / 2),
                 maxWidth: maxWidth)
        }
    }

    private func draw(text: String,
                      size: CGFloat,
                      weight: NSFont.Weight,
                      color: NSColor,
                      centeredAt point: CGPoint,
                      maxWidth: CGFloat? = nil) {
        guard !text.isEmpty, color.alphaComponent > 0.004 else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingMiddle
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: style
        ])
        let width = maxWidth ?? max(attributed.size().width, 10)
        let height = attributed.size().height
        attributed.draw(with: NSRect(x: point.x - width / 2,
                                     y: point.y - height / 2,
                                     width: width,
                                     height: height),
                        options: [.usesLineFragmentOrigin])
    }
}
