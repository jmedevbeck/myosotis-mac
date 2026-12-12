import AppKit

/// Markdown laid out for paper.
///
/// AppKit reads a .md file as plain text, so the `#` and `**` ended up in the
/// PDF. Foundation parses Markdown into blocks and inline styles but draws
/// none of them: this gives each block its look. Headings, lists, quotes,
/// code, rules and simple tables; no images.
enum MarkdownText {
    static let family = "Helvetica Neue"
    static let size: CGFloat = 11

    static func render(_ source: String) -> NSAttributedString? {
        guard let parsed = try? AttributedString(markdown: source, options: .init(
            allowsExtendedAttributes: false, interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible)) else { return nil }

        let out = NSMutableAttributedString()
        var lastBlock: Int?
        var lastRow: Int?
        var lastItem: Int?

        for run in parsed.runs {
            let blocks = run.presentationIntent?.components ?? []
            var text = String(parsed[run.range].characters)

            // A new block starts a new paragraph; the next cell of a table row
            // only moves to the next tab stop.
            if blocks.first?.identity != lastBlock {
                let row = blocks.first(where: { isRow($0.kind) })?.identity
                if out.length > 0 { out.append(NSAttributedString(string: row != nil && row == lastRow ? "\t" : "\n")) }
                lastRow = row
                lastBlock = blocks.first?.identity

                if let i = blocks.firstIndex(where: { if case .listItem = $0.kind { return true }; return false }),
                   blocks[i].identity != lastItem {
                    lastItem = blocks[i].identity
                    var marker = "•"
                    if case let .listItem(ordinal) = blocks[i].kind, i + 1 < blocks.count,
                       case .orderedList = blocks[i + 1].kind { marker = "\(ordinal)." }
                    text = marker + "\t" + text
                }
            }
            if blocks.contains(where: { if case .codeBlock = $0.kind { return true }; return false }),
               text.hasSuffix("\n") {
                text.removeLast()
            }

            var attributes = look(blocks)
            let inline = run.inlinePresentationIntent ?? []
            var font = attributes[.font] as! NSFont
            if inline.contains(.code) {
                font = NSFont(name: "Menlo", size: font.pointSize - 1) ?? font
                attributes[.backgroundColor] = NSColor(white: 0.94, alpha: 1)
            }
            if inline.contains(.stronglyEmphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if inline.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = NSColor(srgbRed: 0.1, green: 0.35, blue: 0.75, alpha: 1)
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            attributes[.font] = font
            out.append(NSAttributedString(string: text, attributes: attributes))
        }
        if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
        return out
    }

    /// Font, colour and paragraph for the innermost block, with indents for
    /// every list and quote around it.
    private static func look(_ blocks: [PresentationIntent.IntentType]) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = 8
        paragraph.lineHeightMultiple = 1.15
        var font = NSFont(name: family, size: size) ?? .systemFont(ofSize: size)
        var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.black]

        let depth = blocks.filter { if case .listItem = $0.kind { return true }; return false }.count
        let quotes = blocks.filter { if case .blockQuote = $0.kind { return true }; return false }.count
        let indent = CGFloat(depth) * 18 + CGFloat(quotes) * 16
        if depth > 0 {
            paragraph.firstLineHeadIndent = indent - 18
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            paragraph.paragraphSpacing = 3
        } else {
            paragraph.firstLineHeadIndent = indent
        }
        paragraph.headIndent = indent
        if quotes > 0 { attributes[.foregroundColor] = NSColor(white: 0.35, alpha: 1) }

        switch blocks.first?.kind {
        case let .header(level):
            let sizes: [CGFloat] = [22, 17, 14, 12.5, 11.5, 11]
            font = NSFont(name: family + " Bold", size: sizes[min(max(level, 1), 6) - 1]) ?? font
            paragraph.paragraphSpacingBefore = level == 1 ? 6 : 10
            paragraph.paragraphSpacing = 6
            paragraph.lineHeightMultiple = 1
        case .codeBlock:
            font = NSFont(name: "Menlo", size: size - 1.5) ?? font
            attributes[.backgroundColor] = NSColor(white: 0.94, alpha: 1)
            paragraph.lineHeightMultiple = 1
            paragraph.paragraphSpacing = 0      // each code line is a paragraph
        case .thematicBreak:
            paragraph.alignment = .center
            attributes[.foregroundColor] = NSColor(white: 0.6, alpha: 1)
        case .tableCell:
            paragraph.tabStops = (1...8).map { NSTextTab(textAlignment: .left, location: CGFloat($0) * 120) }
            paragraph.paragraphSpacing = 3
            if blocks.contains(where: { if case .tableHeaderRow = $0.kind { return true }; return false }) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            }
        default:
            break
        }
        attributes[.font] = font
        attributes[.paragraphStyle] = paragraph
        return attributes
    }

    private static func isRow(_ kind: PresentationIntent.Kind) -> Bool {
        switch kind {
        case .tableRow, .tableHeaderRow: return true
        default: return false
        }
    }
}
