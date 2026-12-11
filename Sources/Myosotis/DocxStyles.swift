import AppKit
import CoreText

/// What AppKit's Word reader leaves out, put back.
///
/// `NSAttributedString` reads a .docx paragraph by paragraph and keeps only
/// what is written on the text itself. Everything a document inherits from
/// its styles -- the « Normal » style's font, size, space after each
/// paragraph, line spacing -- is dropped, and AppKit falls back to Times 12
/// with paragraphs packed together. Most Word documents are written exactly
/// that way, so most came out wrong.
///
/// Kept deliberately small: the document defaults, the Normal style, the
/// theme fonts and the page margins. Not a Word layout engine.
struct DocxStyles {
    var font: String?
    var size: CGFloat?
    /// In points.
    var spaceBefore: CGFloat?
    var spaceAfter: CGFloat?
    /// A multiple of the natural line height, as Word's « auto » rule is.
    var lineMultiple: CGFloat?
    /// In points: top, left, bottom, right.
    var margins: NSEdgeInsets?

    // MARK: Reading

    static func read(_ url: URL) -> DocxStyles {
        let styles = entry("word/styles.xml", of: url) ?? ""
        let theme = entry("word/theme/theme1.xml", of: url) ?? ""
        let document = entry("word/document.xml", of: url) ?? ""
        return parse(styles: styles, theme: theme, document: document)
    }

    /// Pure, so the self-test can feed it XML without a zip.
    static func parse(styles: String, theme: String, document: String) -> DocxStyles {
        var result = DocxStyles()
        // Les valeurs par défaut du document, puis le style Normal par-dessus.
        let blocks = [first(#"<w:docDefaults>.*?</w:docDefaults>"#, in: styles),
                      first(#"<w:style [^>]*w:styleId="Normal"[^>]*>.*?</w:style>"#, in: styles)]
        for block in blocks.compactMap({ $0 }) {
            if let spacing = first(#"<w:spacing [^>]*/>"#, in: block) {
                if let v = attribute("w:after", in: spacing) { result.spaceAfter = v / 20 }
                if let v = attribute("w:before", in: spacing) { result.spaceBefore = v / 20 }
                let rule = first(#"w:lineRule="(\w+)""#, in: spacing, group: 1) ?? "auto"
                if rule == "auto", let v = attribute("w:line", in: spacing) {
                    result.lineMultiple = v / 240
                }
            }
            if let sz = first(#"<w:sz [^>]*/>"#, in: block), let v = attribute("w:val", in: sz) {
                result.size = v / 2
            }
            if let fonts = first(#"<w:rFonts [^>]*/>"#, in: block) {
                if let name = first(#"w:ascii="([^"]+)""#, in: fonts, group: 1) {
                    result.font = name
                } else if let slot = first(#"w:asciiTheme="(\w+)""#, in: fonts, group: 1) {
                    let tag = slot.hasPrefix("major") ? "a:majorFont" : "a:minorFont"
                    if let block = first("<\(tag)>.*?</\(tag)>", in: theme) {
                        result.font = first(#"<a:latin typeface="([^"]+)""#, in: block, group: 1)
                    }
                }
            }
        }
        if let margins = first(#"<w:pgMar [^>]*/>"#, in: document) {
            let side = { (name: String) in attribute(name, in: margins).map { $0 / 20 } }
            if let top = side("w:top"), let left = side("w:left"),
               let bottom = side("w:bottom"), let right = side("w:right") {
                result.margins = NSEdgeInsets(top: top, left: left, bottom: bottom, right: right)
            }
        }
        return result
    }

    // MARK: Applying

    /// Fills in only what the text does not say itself: a paragraph with its
    /// own spacing keeps it, a run in a font other than AppKit's fallback
    /// keeps it.
    func apply(to text: NSAttributedString) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: out.length)
        let family = font.flatMap(Self.resolve)

        out.enumerateAttribute(.font, in: whole) { value, range, _ in
            guard let current = value as? NSFont else { return }
            // AppKit's fallback is Times 12: that is the mark of a run that
            // took its font from a style.
            let fellBack = current.familyName == "Times"
            var size = current.pointSize
            if let wanted = self.size, fellBack, size == 12 { size = wanted }
            var replacement = current
            if fellBack, let family {
                let traits = NSFontManager.shared.traits(of: current)
                replacement = NSFontManager.shared.font(withFamily: family, traits: traits,
                                                       weight: 5, size: size) ?? current
            } else if size != current.pointSize {
                replacement = NSFont(descriptor: current.fontDescriptor, size: size) ?? current
            }
            out.addAttribute(.font, value: replacement, range: range)
        }

        (out.string as NSString).enumerateSubstrings(in: whole, options: .byParagraphs) {
            _, _, enclosing, _ in
            guard enclosing.length > 0 else { return }
            let existing = out.attribute(.paragraphStyle, at: enclosing.location,
                                         effectiveRange: nil) as? NSParagraphStyle
            let style = (existing ?? .default).mutableCopy() as! NSMutableParagraphStyle
            if style.paragraphSpacing == 0, let v = self.spaceAfter { style.paragraphSpacing = v }
            if style.paragraphSpacingBefore == 0, let v = self.spaceBefore {
                style.paragraphSpacingBefore = v
            }
            if style.lineHeightMultiple == 0, let v = self.lineMultiple, v != 1 {
                style.lineHeightMultiple = v
            }
            out.addAttribute(.paragraphStyle, value: style, range: enclosing)
        }
        return out
    }

    /// The family as this Mac can draw it. Word keeps Calibri, Cambria and
    /// the rest inside its own bundle, out of reach of other apps: when Word
    /// is installed they are borrowed for this process only. Otherwise a
    /// sans-serif stands in for the Office sans faces, rather than Times.
    static func resolve(_ family: String) -> String? {
        if NSFontManager.shared.availableMembers(ofFontFamily: family) != nil { return family }
        let folder = URL(fileURLWithPath:
            "/Applications/Microsoft Word.app/Contents/Resources/DFonts")
        let key = family.lowercased().replacingOccurrences(of: " ", with: "")
        if let files = try? FileManager.default.contentsOfDirectory(at: folder,
                                                                     includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent.lowercased().hasPrefix(key) {
                CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
            }
            if NSFontManager.shared.availableMembers(ofFontFamily: family) != nil { return family }
        }
        let sans = ["calibri", "aptos", "arial", "segoe", "verdana", "tahoma", "helvetica"]
        return sans.contains(where: key.hasPrefix) ? "Helvetica Neue" : nil
    }

    // MARK: Helpers

    /// One file out of the .docx, which is a zip. `unzip` ships with macOS.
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

    private static func first(_ pattern: String, in text: String, group: Int = 0) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: group), in: text) else { return nil }
        return String(text[range])
    }

    private static func attribute(_ name: String, in tag: String) -> CGFloat? {
        first("\(name)=\"(-?\\d+)\"", in: tag, group: 1).flatMap(Double.init).map { CGFloat($0) }
    }
}
