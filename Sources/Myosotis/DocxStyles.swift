import AppKit
import CoreText

/// What AppKit's Word reader leaves out, put back.
///
/// `NSAttributedString` reads a .docx paragraph by paragraph and keeps only
/// what is written on the text itself. Everything a paragraph inherits from
/// its style -- the font, size and spacing of « Normal », the size and colour
/// of « Titre 1 » -- is dropped, and AppKit falls back to Times 12 with
/// paragraphs packed together. Most Word documents are written exactly that
/// way. The page itself (margins, orientation, header and footer) is not
/// read at all.
///
/// Kept deliberately small: paragraph styles and their inheritance, theme
/// fonts, the section's page, and plain-text headers and footers with their
/// page numbers. Not a Word layout engine.
struct DocxStyles {
    /// What a style says, every field optional: a style only overrides what
    /// it names.
    struct Look {
        var font: String?
        var size: CGFloat?
        var bold: Bool?
        var italic: Bool?
        var color: NSColor?
        var before: CGFloat?
        var after: CGFloat?
        /// A multiple of the natural line height, as Word's « auto » rule is.
        var line: CGFloat?
        var align: NSTextAlignment?
        /// Only the kind of each tab stop: used to lay out header bands.
        var tabs: [NSTextAlignment]?

        mutating func merge(_ other: Look) {
            font = other.font ?? font
            size = other.size ?? size
            bold = other.bold ?? bold
            italic = other.italic ?? italic
            color = other.color ?? color
            before = other.before ?? before
            after = other.after ?? after
            line = other.line ?? line
            align = other.align ?? align
            tabs = other.tabs ?? tabs
        }
    }

    struct Paragraph {
        var style: String?
        var text: String
        /// The paragraph's own settings, written on it rather than its style.
        var look = Look()
    }

    var base = Look()
    var styles: [String: (parent: String?, look: Look)] = [:]
    var defaultStyle = "Normal"
    var body: [Paragraph] = []
    /// In points: top, left, bottom, right.
    var margins: NSEdgeInsets?
    var landscape = false
    var headerGap: CGFloat = 35.4
    var footerGap: CGFloat = 35.4
    var header: [Paragraph] = []
    var footer: [Paragraph] = []
    /// Set only when the section asks for a different first page.
    var firstHeader: [Paragraph]?
    var firstFooter: [Paragraph]?

    static let pageToken = "\u{E000}"
    static let pagesToken = "\u{E001}"

    // MARK: Reading

    static func read(_ url: URL) -> DocxStyles {
        parse { entry($0, of: url) }
    }

    /// Takes the zip's entries by name, so the self-test can feed it XML.
    static func parse(_ part: (String) -> String?) -> DocxStyles {
        var result = DocxStyles()
        let theme = XNode.parse(part("word/theme/theme1.xml"))
        var themeFonts: [String: String] = [:]
        for (slot, tag) in [("minor", "a:minorFont"), ("major", "a:majorFont")] {
            if let face = theme?.first(tag)?.first("a:latin")?["typeface"] { themeFonts[slot] = face }
        }

        if let styles = XNode.parse(part("word/styles.xml")) {
            if let defaults = styles.first("w:docDefaults") {
                result.base = look(pPr: defaults.first("w:pPrDefault")?.child("w:pPr"),
                                   rPr: defaults.first("w:rPrDefault")?.child("w:rPr"),
                                   theme: themeFonts)
            }
            for style in styles.kids where style.name == "w:style" && style["w:type"] == "paragraph" {
                guard let id = style["w:styleId"] else { continue }
                if style["w:default"] == "1" { result.defaultStyle = id }
                result.styles[id] = (style.child("w:basedOn")?["w:val"],
                                     look(pPr: style.child("w:pPr"), rPr: style.child("w:rPr"),
                                          theme: themeFonts))
            }
        }

        guard let document = XNode.parse(part("word/document.xml")),
              let body = document.first("w:body") else { return result }
        result.body = body.all("w:p").map { paragraph($0, theme: themeFonts) }

        // The last section sets the page; the others are rare in letters.
        guard let section = body.all("w:sectPr").last else { return result }
        if let m = section.child("w:pgMar") {
            let side = { (name: String) in m[name].flatMap(Double.init).map { CGFloat($0) / 20 } }
            if let top = side("w:top"), let left = side("w:left"),
               let bottom = side("w:bottom"), let right = side("w:right") {
                // Word lets a margin be negative (« do not move the text »).
                result.margins = NSEdgeInsets(top: abs(top), left: left, bottom: abs(bottom), right: right)
            }
            if let v = side("w:header") { result.headerGap = v }
            if let v = side("w:footer") { result.footerGap = v }
        }
        if let size = section.child("w:pgSz") {
            let w = size["w:w"].flatMap(Double.init) ?? 0
            let h = size["w:h"].flatMap(Double.init) ?? 0
            result.landscape = size["w:orient"] == "landscape" || w > h
        }

        // Headers and footers live in their own parts, named in the rels.
        var targets: [String: String] = [:]
        for rel in XNode.parse(part("word/_rels/document.xml.rels"))?.all("Relationship") ?? [] {
            if let id = rel["Id"], let target = rel["Target"] { targets[id] = target }
        }
        func band(_ kind: String, _ type: String) -> [Paragraph]? {
            guard let ref = section.kids.first(where: { $0.name == "w:\(kind)Reference" && $0["w:type"] == type }),
                  let id = ref["r:id"], let target = targets[id],
                  let xml = XNode.parse(part("word/" + target)) else { return nil }
            return xml.all("w:p").map { paragraph($0, theme: themeFonts) }
        }
        result.header = band("header", "default") ?? []
        result.footer = band("footer", "default") ?? []
        if section.child("w:titlePg").map(on) == true {
            result.firstHeader = band("header", "first") ?? []
            result.firstFooter = band("footer", "first") ?? []
        }
        return result
    }

    /// An OpenDocument text. AppKit applies its named styles, but a paragraph
    /// that names none loses the document's default style: put that back.
    static func readODT(_ url: URL) -> DocxStyles {
        var result = DocxStyles()
        result.defaultStyle = ""
        guard let styles = XNode.parse(entry("styles.xml", of: url)),
              let defaults = styles.all("style:default-style")
                .first(where: { $0["style:family"] == "paragraph" }) else { return result }
        if let p = defaults.child("style:paragraph-properties") {
            result.base.before = p["fo:margin-top"].flatMap(length)
            result.base.after = p["fo:margin-bottom"].flatMap(length)
            if let height = p["fo:line-height"], height.hasSuffix("%") {
                result.base.line = Double(height.dropLast()).map { CGFloat($0) / 100 }
            }
            switch p["fo:text-align"] {
            case "center": result.base.align = .center
            case "end", "right": result.base.align = .right
            case "justify": result.base.align = .justified
            default: break
            }
        }
        if let t = defaults.child("style:text-properties") {
            result.base.size = t["fo:font-size"].flatMap(length)
            result.base.font = (t["fo:font-family"] ?? t["style:font-name"])?
                .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        }
        return result
    }

    // MARK: Applying

    /// Fills in only what the text does not say itself. A paragraph that
    /// sets its own spacing keeps it; a run AppKit gave a real font keeps it.
    func apply(to text: NSAttributedString) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: out.length)
        var matcher = Matcher(body.map { Self.bare($0.text) })

        (out.string as NSString).enumerateSubstrings(in: whole, options: .byParagraphs) {
            content, _, enclosing, _ in
            guard enclosing.length > 0 else { return }
            let found = matcher.next(Self.bare(content ?? ""))
            var look = resolve(found.map { body[$0].style ?? defaultStyle } ?? defaultStyle)
            if let found { look.merge(body[found].look) }
            // A paragraph not found in the document is styled only if AppKit
            // left it bare too: otherwise it is not ours to guess.
            if found == nil, !Self.fellBack(out.attribute(.font, at: enclosing.location,
                                                          effectiveRange: nil) as? NSFont) { return }
            style(out, range: enclosing, with: look)
        }
        return out
    }

    private func style(_ out: NSMutableAttributedString, range: NSRange, with look: Look) {
        let family = look.font.flatMap(Self.family)
        out.enumerateAttribute(.font, in: range) { value, run, _ in
            guard let current = value as? NSFont, Self.fellBack(current) else { return }
            let size = current.pointSize == 12 ? (look.size ?? 12) : current.pointSize
            var traits = NSFontManager.shared.traits(of: current)
            if look.bold == true { traits.insert(.boldFontMask) }
            if look.italic == true { traits.insert(.italicFontMask) }
            let font = NSFontManager.shared.font(withFamily: family ?? current.familyName ?? "Times",
                                                 traits: traits, weight: 5, size: size) ?? current
            out.addAttribute(.font, value: font, range: run)
            if let color = look.color, out.attribute(.foregroundColor, at: run.location,
                                                     effectiveRange: nil) == nil {
                out.addAttribute(.foregroundColor, value: color, range: run)
            }
        }
        let existing = out.attribute(.paragraphStyle, at: range.location,
                                     effectiveRange: nil) as? NSParagraphStyle
        let paragraph = (existing ?? .default).mutableCopy() as! NSMutableParagraphStyle
        if paragraph.paragraphSpacing == 0, let v = look.after { paragraph.paragraphSpacing = v }
        if paragraph.paragraphSpacingBefore == 0, let v = look.before { paragraph.paragraphSpacingBefore = v }
        if paragraph.lineHeightMultiple == 0, let v = look.line, v != 1 { paragraph.lineHeightMultiple = v }
        if paragraph.alignment == .natural, let v = look.align { paragraph.alignment = v }
        out.addAttribute(.paragraphStyle, value: paragraph, range: range)
    }

    /// A style with everything it inherits: defaults, then the chain of
    /// `basedOn` from the root down.
    func resolve(_ id: String) -> Look {
        var chain: [Look] = []
        var current: String? = id
        while let name = current, let entry = styles[name], chain.count < 12 {
            chain.append(entry.look)
            current = entry.parent
        }
        var look = base
        for step in chain.reversed() { look.merge(step) }
        return look
    }

    // MARK: Header and footer

    /// Draws into the current, flipped graphics context.
    func drawBands(page: Int, of pages: Int, sheet: CGSize, inset: NSEdgeInsets) {
        let first = page == 1
        draw(first ? (firstHeader ?? header) : header, page: page, of: pages,
             sheet: sheet, inset: inset, top: headerGap)
        draw(first ? (firstFooter ?? footer) : footer, page: page, of: pages,
             sheet: sheet, inset: inset, bottom: footerGap)
    }

    private func draw(_ paragraphs: [Paragraph], page: Int, of pages: Int, sheet: CGSize,
                      inset: NSEdgeInsets, top: CGFloat? = nil, bottom: CGFloat? = nil) {
        var lines = paragraphs
        while lines.first.map({ Self.bare($0.text).isEmpty }) == true { lines.removeFirst() }
        while lines.last.map({ Self.bare($0.text).isEmpty }) == true { lines.removeLast() }
        guard !lines.isEmpty else { return }

        let set: [(look: Look, font: NSFont, text: String)] = lines.map { paragraph in
            var look = resolve(paragraph.style ?? defaultStyle)
            look.merge(paragraph.look)
            var traits: NSFontTraitMask = []
            if look.bold == true { traits.insert(.boldFontMask) }
            if look.italic == true { traits.insert(.italicFontMask) }
            let family = look.font.flatMap(Self.family) ?? "Helvetica Neue"
            let font = NSFontManager.shared.font(withFamily: family, traits: traits, weight: 5,
                                                 size: look.size ?? 11) ?? .systemFont(ofSize: 10)
            let text = paragraph.text
                .replacingOccurrences(of: Self.pageToken, with: "\(page)")
                .replacingOccurrences(of: Self.pagesToken, with: "\(pages)")
            return (look, font, text)
        }
        let heights = set.map { ceil($0.font.ascender - $0.font.descender + $0.font.leading) }
        var y = top ?? (sheet.height - (bottom ?? 0) - heights.reduce(0, +))
        let left = inset.left, right = sheet.width - inset.right

        for (line, height) in zip(set, heights) {
            let parts = line.text.components(separatedBy: "\t")
            // Word lays a header out with tab stops: usually centre, then right.
            let kinds: [NSTextAlignment] = parts.count == 1
                ? [line.look.align ?? .left]
                : [.left] + (line.look.tabs?.isEmpty == false ? line.look.tabs!
                             : parts.count == 2 ? [.right] : [.center, .right])
            for (index, part) in parts.enumerated() where !part.isEmpty {
                let string = NSAttributedString(string: part, attributes: [
                    .font: line.font, .foregroundColor: line.look.color ?? NSColor.black])
                let width = string.size().width
                let x: CGFloat
                switch index < kinds.count ? kinds[index] : .right {
                case .center: x = (left + right - width) / 2
                case .right: x = right - width
                default: x = left
                }
                string.draw(at: CGPoint(x: x, y: y))
            }
            y += height
        }
    }

    // MARK: Fonts

    /// The family as this Mac can draw it. Word keeps Calibri, Cambria and
    /// the rest inside its own bundle, out of reach of other apps: when Word
    /// is installed they are borrowed for this process only. Otherwise a
    /// sans-serif stands in for the Office sans faces, rather than Times.
    static func family(_ name: String) -> String? {
        if NSFontManager.shared.availableMembers(ofFontFamily: name) != nil { return name }
        _ = borrowWordFonts
        if NSFontManager.shared.availableMembers(ofFontFamily: name) != nil { return name }
        let key = name.lowercased()
        let sans = ["calibri", "aptos", "arial", "segoe", "verdana", "tahoma", "helvetica", "liberation sans"]
        return sans.contains(where: key.hasPrefix) ? "Helvetica Neue" : nil
    }

    private static let borrowWordFonts: Void = {
        let folder = URL(fileURLWithPath: "/Applications/Microsoft Word.app/Contents/Resources/DFonts")
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil) else { return }
        let fonts = files.filter { ["ttf", "ttc", "otf"].contains($0.pathExtension.lowercased()) }
        CTFontManagerRegisterFontURLs(fonts as CFArray, .process, false, nil)
    }()

    // MARK: Helpers

    /// AppKit's fallback is Times 12: the mark of a run that took its font
    /// from a style.
    private static func fellBack(_ font: NSFont?) -> Bool {
        font?.familyName == "Times"
    }

    /// Text reduced to what both readers agree on, for matching paragraphs.
    static func bare(_ text: String) -> String {
        String(text.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0)
                && $0 != "\u{FFFC}" && !(0xE000...0xE001).contains($0.value)
        }.map(Character.init))
    }

    /// Walks the document's paragraphs alongside AppKit's. A Word line break
    /// can split one into several, so a paragraph is consumed piece by piece.
    private struct Matcher {
        let texts: [String]
        var index = 0
        var rest: Substring

        init(_ texts: [String]) {
            self.texts = texts
            rest = texts.first.map { $0[...] } ?? ""
        }

        mutating func next(_ text: String) -> Int? {
            for k in index..<min(index + 40, texts.count) {
                let candidate = k == index ? rest : texts[k][...]
                guard text.isEmpty ? candidate.isEmpty : candidate.hasPrefix(text) else { continue }
                rest = candidate.dropFirst(text.count)
                index = k
                if rest.isEmpty {
                    index = k + 1
                    rest = index < texts.count ? texts[index][...] : ""
                }
                return k
            }
            return nil
        }
    }

    private static func paragraph(_ node: XNode, theme: [String: String]) -> Paragraph {
        let pPr = node.child("w:pPr")
        return Paragraph(style: pPr?.child("w:pStyle")?["w:val"], text: text(of: node),
                         look: look(pPr: pPr, rPr: nil, theme: theme))
    }

    /// The paragraph's words, with PAGE and NUMPAGES fields as tokens.
    private static func text(of paragraph: XNode) -> String {
        var out = ""
        var field: (instruction: String, separated: Bool, shown: Bool)?
        func token(_ instruction: String) -> String? {
            switch instruction.trimmingCharacters(in: .whitespaces).split(separator: " ").first?.uppercased() {
            case "PAGE": return pageToken
            case "NUMPAGES", "SECTIONPAGES": return pagesToken
            default: return nil
            }
        }
        func visit(_ node: XNode) {
            switch node.name {
            case "w:pPr", "w:rPr", "w:p": return
            case "w:fldSimple":
                if let t = token(node["w:instr"] ?? "") { out += t } else { node.kids.forEach(visit) }
            case "w:fldChar":
                switch node["w:fldCharType"] {
                case "begin": field = ("", false, false)
                case "separate":
                    field?.separated = true
                    if let f = field, let t = token(f.instruction) { out += t; field?.shown = true }
                case "end":
                    if let f = field, !f.separated, let t = token(f.instruction) { out += t }
                    field = nil
                default: break
                }
            case "w:instrText": field?.instruction += node.text
            case "w:t":
                if let f = field, !f.separated || f.shown { return }
                out += node.text
            case "w:tab": out += "\t"
            case "w:br", "w:cr": out += "\n"
            default: node.kids.forEach(visit)
            }
        }
        paragraph.kids.forEach(visit)
        return out
    }

    private static func look(pPr: XNode?, rPr: XNode?, theme: [String: String]) -> Look {
        var look = Look()
        if let spacing = pPr?.child("w:spacing") {
            look.after = spacing["w:after"].flatMap(Double.init).map { CGFloat($0) / 20 }
            look.before = spacing["w:before"].flatMap(Double.init).map { CGFloat($0) / 20 }
            if (spacing["w:lineRule"] ?? "auto") == "auto", let v = spacing["w:line"].flatMap(Double.init) {
                look.line = CGFloat(v) / 240
            }
        }
        switch pPr?.child("w:jc")?["w:val"] {
        case "center": look.align = .center
        case "right", "end": look.align = .right
        case "both", "distribute": look.align = .justified
        case "left", "start": look.align = .left
        default: break
        }
        if let tabs = pPr?.child("w:tabs") {
            look.tabs = tabs.kids.compactMap {
                switch $0["w:val"] {
                case "center": return .center
                case "right", "end": return .right
                case "left", "start": return .left
                default: return nil
                }
            }
        }
        guard let rPr else { return look }
        if let fonts = rPr.child("w:rFonts") {
            if let name = fonts["w:ascii"] {
                look.font = name
            } else if let slot = fonts["w:asciiTheme"] {
                look.font = theme[slot.hasPrefix("major") ? "major" : "minor"]
            }
        }
        look.size = rPr.child("w:sz")?["w:val"].flatMap(Double.init).map { CGFloat($0) / 2 }
        look.bold = rPr.child("w:b").map(on)
        look.italic = rPr.child("w:i").map(on)
        if let hex = rPr.child("w:color")?["w:val"], hex.count == 6, let v = Int(hex, radix: 16) {
            look.color = NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255,
                                 blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        return look
    }

    private static func on(_ node: XNode) -> Bool {
        !["0", "false", "off", "none"].contains(node["w:val"] ?? "1")
    }

    /// An OpenDocument length in points: « 0.5cm », « 11pt »…
    private static func length(_ text: String) -> CGFloat? {
        let units: [(String, CGFloat)] = [("cm", 28.3465), ("mm", 2.83465), ("in", 72), ("pt", 1), ("pc", 12)]
        for (unit, scale) in units where text.hasSuffix(unit) {
            return Double(text.dropLast(unit.count)).map { CGFloat($0) * scale }
        }
        return nil
    }

    /// One file out of the zip. `unzip` ships with macOS.
    private static func entry(_ name: String, of url: URL) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, name]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Just enough of an XML tree to ask a Word part questions.
final class XNode {
    let name: String
    let attributes: [String: String]
    var kids: [XNode] = []
    var text = ""

    init(_ name: String, _ attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(_ attribute: String) -> String? { attributes[attribute] }

    func child(_ name: String) -> XNode? { kids.first { $0.name == name } }

    /// Every descendant with that name, in document order.
    func all(_ name: String) -> [XNode] {
        var found: [XNode] = []
        func walk(_ node: XNode) {
            for kid in node.kids {
                if kid.name == name { found.append(kid) }
                walk(kid)
            }
        }
        walk(self)
        return found
    }

    func first(_ name: String) -> XNode? {
        for kid in kids {
            if kid.name == name { return kid }
            if let deeper = kid.first(name) { return deeper }
        }
        return nil
    }

    static func parse(_ xml: String?) -> XNode? {
        guard let data = xml?.data(using: .utf8) else { return nil }
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        return parser.parse() ? builder.root.kids.first : nil
    }

    private final class Builder: NSObject, XMLParserDelegate {
        let root = XNode("", [:])
        lazy var stack = [root]

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            let node = XNode(name, attributes)
            stack.last?.kids.append(node)
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                    qualifiedName: String?) {
            stack.removeLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }
    }
}
