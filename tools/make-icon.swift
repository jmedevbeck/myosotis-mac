import AppKit

// Ton dessin : des traits clairs sur du transparent. Il est fait pour un fond
// sombre, donc le fond de l'icône est sombre et le trait reste tel quel.
let source = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))!
let outDir = URL(fileURLWithPath: CommandLine.arguments[2])
// Ton fichier a beaucoup de marge vide autour du dessin. On recadre sur
// l'encre, sinon la fleur sort minuscule au milieu de l'icône.
func inkBounds(_ rep: NSBitmapImageRep) -> NSRect {
    guard let data = rep.bitmapData else { return NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh) }
    let spp = rep.samplesPerPixel, row = rep.bytesPerRow
    var minX = rep.pixelsWide, minY = rep.pixelsHigh, maxX = 0, maxY = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            let a = spp >= 4 ? Int((data + y*row + x*spp)[3]) : 255
            guard a > 24 else { continue }
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
    }
    guard maxX > minX else { return NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh) }
    return NSRect(x: minX, y: rep.pixelsHigh - 1 - maxY,
                  width: maxX - minX + 1, height: maxY - minY + 1)
}

let ink = inkBounds(source)
let full = NSImage(size: NSSize(width: source.pixelsWide, height: source.pixelsHigh))
full.addRepresentation(source)
// carré, centré sur l'encre, pour que la fleur ne soit pas déformée
let span = max(ink.width, ink.height)
let crop = NSRect(x: ink.midX - span/2, y: ink.midY - span/2, width: span, height: span)
let mark = NSImage(size: NSSize(width: span, height: span))
mark.lockFocus()
full.draw(in: NSRect(x: 0, y: 0, width: span, height: span),
          from: crop, operation: .copy, fraction: 1)
mark.unlockFocus()
let inkMark = tinted(mark, NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.16, alpha: 1))
print("encre : \(Int(ink.width))x\(Int(ink.height)) dans \(source.pixelsWide)")

/// Le dessin repeint en encre sombre. Il faut le faire dans son propre calque
/// transparent : `.sourceAtop` appliqué sur l'icône entière peindrait aussi le
/// fond, qui est déjà opaque à ce moment-là.
func tinted(_ image: NSImage, _ colour: NSColor) -> NSImage {
    let out = NSImage(size: image.size)
    out.lockFocus()
    NSGraphicsContext.current!.cgContext.clear(
        CGRect(origin: .zero, size: image.size))
    let whole = NSRect(origin: .zero, size: image.size)
    image.draw(in: whole, from: .zero, operation: .sourceOver, fraction: 1)
    colour.setFill()
    whole.fill(using: .sourceAtop)
    out.unlockFocus()
    return out
}

func hex(_ s: String) -> NSColor {
    var v: UInt64 = 0
    Scanner(string: s.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v)
    return NSColor(calibratedRed: CGFloat((v >> 16) & 0xFF)/255,
                   green: CGFloat((v >> 8) & 0xFF)/255,
                   blue: CGFloat(v & 0xFF)/255, alpha: 1)
}

/// Un carré arrondi aux proportions macOS : contenu de 824 dans une toile de
/// 1024, rayon de 185. Tout est mis à l'échelle pour les autres tailles.
func icon(side: CGFloat, bare: Bool, ink: Bool = false) -> NSBitmapImageRep {
    let scale = side / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: Int(side), pixelsHigh: Int(side),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.cgContext.clear(CGRect(x: 0, y: 0, width: side, height: side))

    // Bord à bord. Une marge ici donnerait une icône dans l'icône : macOS
    // applique sa propre forme au carré entier, et un carré arrondi dessiné en
    // retrait flotte au milieu avec du vide autour -- ce que font les icônes
    // bricolées et pas celles du système.
    let box = NSRect(x: 0, y: 0, width: side, height: side)
    if !bare {
        let shape = NSBezierPath(roundedRect: box,
                                 xRadius: 229 * scale, yRadius: 229 * scale)
        shape.addClip()
        if ink {
            NSGradient(colors: [hex("#FFFFFF"), hex("#E4E8F0")])!.draw(in: box, angle: -90)
        } else {
            NSGradient(colors: [hex("#1A2234"), hex("#070A11")])!.draw(in: box, angle: -90)
        }
    }

    let markSide = box.width * 0.62
    let rect = NSRect(x: box.midX - markSide/2, y: box.midY - markSide/2,
                      width: markSide, height: markSide)
    // À 16 px, six pétales évidés ne tiennent pas : le trait et le vide qu'il
    // entoure font chacun moins d'un pixel, et tout se remplit. Le dessin y
    // est donc remplacé par sa silhouette — six pastilles et un cœur, pleins.
    // Même fleur, lisible, plutôt que le même dessin illisible.
    if side <= 20 {
        (ink ? hex("#141A28") : NSColor.white).setFill()
        let c = CGPoint(x: box.midX, y: box.midY)
        let ring = box.width * 0.26
        let petal = box.width * 0.10
        for step in 0..<6 {
            let a = CGFloat.pi / 2 + CGFloat(step) / 6 * 2 * .pi
            NSBezierPath(ovalIn: NSRect(x: c.x + cos(a) * ring - petal,
                                        y: c.y + sin(a) * ring - petal,
                                        width: petal * 2, height: petal * 2)).fill()
        }
        let heart = box.width * 0.085
        NSBezierPath(ovalIn: NSRect(x: c.x - heart, y: c.y - heart,
                                    width: heart * 2, height: heart * 2)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // À petite taille, le trait fin du dessin tombe sous le pixel et devient
    // une bouillie grise. On le grossit avant de le poser : le même dessin,
    // redessiné sur un petit cercle de décalages, ce qui épaissit le trait sans
    // en changer la forme. Rien au-dessus de 64 px, où il se tient tout seul.
    let art = ink ? inkMark : mark
    // Mesuré en pixels de l'icône : à 16 px, une unité est un pixel. Le but
    // est d'ajouter une fraction de pixel au trait, pas de le noyer.
    let fatten: CGFloat = side <= 16 ? 0.3 : (side <= 32 ? 0.45 : (side <= 64 ? 0.8 : 0))
    if fatten > 0 {
        for step in 0..<8 {
            let a = CGFloat(step) / 8 * 2 * .pi
            art.draw(in: rect.offsetBy(dx: cos(a) * fatten, dy: sin(a) * fatten),
                     from: .zero, operation: .sourceOver, fraction: 1)
        }
    }
    art.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func write(_ rep: NSBitmapImageRep, _ url: URL) {
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let set = outDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
let wantInk = CommandLine.arguments.count > 3 && CommandLine.arguments[3] == "ink"
for (pt, name) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"),
                   (128, "128x128"), (256, "128x128@2x"), (256, "256x256"),
                   (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
    write(icon(side: CGFloat(pt), bare: false, ink: wantInk),
          set.appendingPathComponent("icon_\(name).png"))
}
write(icon(side: 512, bare: false, ink: false), outDir.appendingPathComponent("apercu-sombre.png"))
write(icon(side: 512, bare: false, ink: true), outDir.appendingPathComponent("apercu-clair.png"))

// Une version pour la barre des menus : le trait seul, en gabarit.
let bar = icon(side: 72, bare: true)
write(bar, outDir.appendingPathComponent("barre.png"))

// planche : les tailles réelles, agrandies au pixel près pour juger
let strip = NSImage(size: NSSize(width: 760, height: 210))
strip.lockFocus()
NSColor(calibratedWhite: 0.92, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: 760, height: 210).fill()
var x: CGFloat = 20
for pt in [16, 32, 64, 128] {
    let r = icon(side: CGFloat(pt), bare: false, ink: wantInk)
    let img = NSImage(size: NSSize(width: pt, height: pt)); img.addRepresentation(r)
    NSGraphicsContext.current!.imageInterpolation = .none
    img.draw(in: NSRect(x: x, y: 40, width: 128, height: 128))
    ("\(pt) px" as NSString).draw(at: NSPoint(x: x, y: 14), withAttributes: [
        .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
    // taille réelle à côté
    NSGraphicsContext.current!.imageInterpolation = .default
    img.draw(in: NSRect(x: x + 134, y: 40 + 128 - CGFloat(pt), width: CGFloat(pt), height: CGFloat(pt)))
    x += 185
}
strip.unlockFocus()
let srep = NSBitmapImageRep(data: strip.tiffRepresentation!)!
write(srep, outDir.appendingPathComponent("tailles.png"))
print("iconset écrit")
