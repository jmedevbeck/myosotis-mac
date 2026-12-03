import AppKit

/// Petals can be cut straight or rounded. Purely visual: hit testing never
/// changes, so a theme can never make a petal harder to land on.
enum CornerStyle: String, CaseIterable {
    case square
    case rounded

    var label: String {
        switch self {
        case .square:  return L("Square corners")
        case .rounded: return L("Rounded corners")
        }
    }

    /// Corner radius for a petal of the wheel, in points.
    var petalCorner: CGFloat {
        switch self {
        case .square:  return 0
        case .rounded: return 14
        }
    }

    /// Settings tiles are smaller, so they get a smaller radius.
    var tileCorner: CGFloat {
        switch self {
        case .square:  return 0
        case .rounded: return 9
        }
    }
}

/// One petal's or tile's colours.
struct Paint {
    var fill: NSColor
    var stroke: NSColor
    var label: NSColor
    var sub: NSColor
    var size: NSColor
    var dot: NSColor = .clear
}

struct HubPaint {
    var fill: NSColor
    var stroke: NSColor
    var title: NSColor
    var caption: NSColor
}

/// A named palette. `petal` is a function of the slot index so a theme can tie a
/// hue to a position: in Spectre, the same format keeps the same colour.
struct Theme {
    let id: String
    /// Also the translation key, so a theme name reads in the
    /// interface language while `id` keeps the stored value stable.
    let name: String
    var label: String { L(name) }
    let strokeWidth: CGFloat
    let petal: (_ index: Int, _ count: Int) -> Paint
    let open: Paint
    let off: Paint
    let option: Paint
    let optionOn: Paint
    let hub: HubPaint

    static let all: [Theme] = [.nuit, .vitrail, .spectre]

    static func named(_ id: String) -> Theme {
        all.first { $0.id == id } ?? .nuit
    }

    // MARK: Nuit — nearly black glass, one accent. Behaves like a system menu.

    static let nuit = Theme(
        id: "nuit",
        name: "Night",
        strokeWidth: 1,
        petal: { i, _ in
            Paint(fill: hsl(232 + Double(i) * 7, 26, 11, 0.80),
                  stroke: white(0.10),
                  label: hex("#F2F5FF"),
                  sub: hex("#F2F5FF", 0.48),
                  size: hex("#8FB4FF"),
                  dot: white(0.34))
        },
        open: Paint(fill: rgba(43, 78, 168, 0.62), stroke: hex("#8FB4FF", 0.5),
                    label: .white, sub: white(0.60), size: hex("#DCE8FF"), dot: .white),
        off: Paint(fill: rgba(12, 14, 20, 0.46), stroke: white(0.06),
                   label: white(0.26), sub: white(0.18), size: white(0.20)),
        option: Paint(fill: rgba(9, 11, 17, 0.84), stroke: white(0.10),
                      label: hex("#E8EEFB"), sub: .clear, size: hex("#E8EEFB", 0.55)),
        optionOn: Paint(fill: hex("#5B8CFF"), stroke: white(0.5),
                        label: hex("#061024"), sub: .clear, size: hex("#061024", 0.72)),
        hub: HubPaint(fill: rgba(7, 9, 15, 0.90), stroke: white(0.14),
                      title: hex("#F2F5FF"), caption: hex("#F2F5FF", 0.5))
    )

    // MARK: Vitrail — six coloured glasses held by black leading.

    private static let glass = ["#16357F", "#0E5A3C", "#8A5208", "#7C1230",
                               "#4B1D6B", "#0B4E57", "#8A1A4F", "#1C5E7A"]

    static let vitrail = Theme(
        id: "vitrail",
        name: "Stained glass",
        strokeWidth: 3,                       // the lead holding the glass
        petal: { i, _ in
            Paint(fill: hex(glass[i % glass.count]),
                  stroke: hex("#05060A"),
                  label: hex("#FFF6E6"),
                  sub: hex("#FFF6E6", 0.56),
                  size: hex("#FFD79A"),
                  dot: hex("#FFD79A", 0.6))
        },
        open: Paint(fill: hex("#2A5BC9"), stroke: hex("#05060A"),
                    label: .white, sub: white(0.66), size: hex("#FFE9BF"), dot: .white),
        off: Paint(fill: hex("#1A1B21"), stroke: hex("#05060A"),
                   label: hex("#FFF6E6", 0.24), sub: hex("#FFF6E6", 0.16), size: .clear),
        option: Paint(fill: hex("#0D1020"), stroke: hex("#05060A"),
                      label: hex("#FFF6E6"), sub: .clear, size: hex("#FFF6E6", 0.5)),
        optionOn: Paint(fill: hex("#D9A33A"), stroke: hex("#05060A"),
                        label: hex("#1A1203"), sub: .clear, size: hex("#1A1203", 0.7)),
        hub: HubPaint(fill: hex("#05060A"), stroke: hex("#FFD79A", 0.22),
                      title: hex("#FFF6E6"), caption: hex("#FFF6E6", 0.5))
    )

    // MARK: Spectre — one hue per format, always the same one.

    /// Half a turn of the colour wheel spread over the slots, so the span is the
    /// same whether a ring holds four petals or seven.
    private static func spectreHue(_ index: Int, _ count: Int) -> Double {
        268 - Double(index) * (210 / Double(max(count - 1, 1)))
    }

    static let spectre = Theme(
        id: "spectre",
        name: "Spectrum",
        strokeWidth: 1,
        petal: { i, n in
            Paint(fill: hsl(spectreHue(i, n), 64, 44, 0.90),
                  stroke: white(0.16),
                  label: .white,
                  sub: white(0.62),
                  size: white(0.94),
                  dot: white(0.5))
        },
        open: Paint(fill: hsl(268, 72, 56, 0.95), stroke: white(0.5),
                    label: .white, sub: white(0.7), size: .white, dot: .white),
        off: Paint(fill: hsl(220, 8, 24, 0.86), stroke: white(0.08),
                   label: white(0.26), sub: white(0.18), size: .clear),
        option: Paint(fill: hsl(268, 58, 24, 0.94), stroke: white(0.12),
                      label: hex("#F3EBFF"), sub: .clear, size: hex("#F3EBFF", 0.58)),
        optionOn: Paint(fill: hsl(268, 88, 68, 1), stroke: white(0.6),
                        label: hex("#17062B"), sub: .clear, size: hex("#17062B", 0.7)),
        hub: HubPaint(fill: rgba(11, 13, 18, 0.92), stroke: white(0.16),
                      title: .white, caption: white(0.52))
    )

    // MARK: - Colour helpers

    private static func white(_ alpha: Double) -> NSColor {
        NSColor(white: 1, alpha: alpha)
    }

    private static func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
    }

    private static func hex(_ string: String, _ alpha: Double = 1) -> NSColor {
        var value: UInt64 = 0
        Scanner(string: String(string.dropFirst())).scanHexInt64(&value)
        return NSColor(srgbRed: Double((value >> 16) & 0xFF) / 255,
                       green: Double((value >> 8) & 0xFF) / 255,
                       blue: Double(value & 0xFF) / 255,
                       alpha: alpha)
    }

    /// CSS-style HSL, because the palettes were designed in it and HSB would
    /// shift every lightness.
    private static func hsl(_ hue: Double, _ saturation: Double,
                            _ lightness: Double, _ alpha: Double) -> NSColor {
        let h = ((hue.truncatingRemainder(dividingBy: 360)) + 360)
            .truncatingRemainder(dividingBy: 360) / 360
        let s = saturation / 100
        let l = lightness / 100
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h * 6).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let (r, g, b): (Double, Double, Double)
        switch Int(h * 6) % 6 {
        case 0:  (r, g, b) = (c, x, 0)
        case 1:  (r, g, b) = (x, c, 0)
        case 2:  (r, g, b) = (0, c, x)
        case 3:  (r, g, b) = (0, x, c)
        case 4:  (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        return NSColor(srgbRed: r + m, green: g + m, blue: b + m, alpha: alpha)
    }
}

/// Theme and corner style, remembered between launches.
enum ThemeStore {
    private static let themeKey = "theme"
    private static let cornerKey = "corners"

    static var theme: Theme {
        get { Theme.named(UserDefaults.standard.string(forKey: themeKey) ?? "vitrail") }
        set { UserDefaults.standard.set(newValue.id, forKey: themeKey) }
    }

    static var corners: CornerStyle {
        get {
            CornerStyle(rawValue: UserDefaults.standard.string(forKey: cornerKey) ?? "")
                ?? .rounded
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: cornerKey) }
    }
}
