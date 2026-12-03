import AppKit

/// Little pictures for the Appearance menu, so a theme can be recognised
/// without being applied first.
///
/// Each setting is previewed by what it actually changes: a theme changes
/// colours, so it gets a rosette in its own palette; a corner style changes
/// shape, so it gets the settings band's own tiles, cut square or rounded.
/// Nothing here fakes the other half -- a 24-point rosette cannot show a
/// 14-point corner radius honestly, so it does not try.
enum ThemeSwatch {

    private static let side: CGFloat = 24
    private static var box: NSSize { NSSize(width: side, height: side) }

    /// Six sectors and a heart, in one theme's colours.
    static func rosette(_ theme: Theme) -> NSImage {
        let image = NSImage(size: box, flipped: false) { _ in
            let centre = CGPoint(x: side / 2, y: side / 2)
            let inner: CGFloat = 3.6
            let outer: CGFloat = 11
            let count = 6
            let step = 360.0 / CGFloat(count)
            // A degree and a half each side: the channel has to stay visible at
            // this size, where the real wheel's 4.5 points would close up.
            let gap: CGFloat = 1.5

            for index in 0..<count {
                let paint = theme.petal(index, count)
                // Sector 0 points up, the rest run clockwise, as on the wheel.
                let mid = 90 - CGFloat(index) * step
                let from = mid - step / 2 + gap
                let to = mid + step / 2 - gap

                let path = NSBezierPath()
                path.appendArc(withCenter: centre, radius: outer,
                               startAngle: from, endAngle: to)
                path.appendArc(withCenter: centre, radius: inner,
                               startAngle: to, endAngle: from, clockwise: true)
                path.close()
                paint.fill.setFill()
                path.fill()
                paint.stroke.setStroke()
                path.lineWidth = 0.5
                path.stroke()
            }

            let heart = NSBezierPath(ovalIn: NSRect(x: centre.x - inner + 0.4,
                                                    y: centre.y - inner + 0.4,
                                                    width: (inner - 0.4) * 2,
                                                    height: (inner - 0.4) * 2))
            theme.hub.fill.setFill()
            heart.fill()
            theme.hub.stroke.setStroke()
            heart.lineWidth = 0.5
            heart.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Three tiles of the settings band, cut the way this style cuts them.
    static func corners(_ style: CornerStyle, theme: Theme) -> NSImage {
        let image = NSImage(size: box, flipped: false) { _ in
            let width: CGFloat = 6
            let height: CGFloat = 15
            let gap: CGFloat = 2
            let total = width * 3 + gap * 2
            var x = (side - total) / 2
            let y = (side - height) / 2
            // Scaled from the real tile radius the same way the tile is: the
            // shape is the point, so it must read at a glance.
            let radius = style == .rounded ? width / 2.4 : 0

            for index in 0..<3 {
                let paint = index == 1 ? theme.optionOn : theme.option
                let tile = NSBezierPath(roundedRect: NSRect(x: x, y: y,
                                                            width: width,
                                                            height: height),
                                        xRadius: radius, yRadius: radius)
                paint.fill.setFill()
                tile.fill()
                paint.stroke.setStroke()
                tile.lineWidth = 0.5
                tile.stroke()
                x += width + gap
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
