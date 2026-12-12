import AppKit
import PDFKit
import Quartz
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

/// Paper for a generated page, in PostScript points.
enum Paper: String {
    case a4, letter, a5
    /// The image's own size, one pixel per point: no sheet, no margin.
    case fit

    var size: CGSize? {
        switch self {
        case .a4:     return CGSize(width: 595.276, height: 841.890)
        case .letter: return CGSize(width: 612, height: 792)
        case .a5:     return CGSize(width: 419.528, height: 595.276)
        case .fit:    return nil
        }
    }

    var label: String {
        switch self {
        case .a4:     return "A4"
        case .letter: return L("US Letter")
        case .a5:     return L("A5 (half A4)")
        case .fit:    return L("Native size")
        }
    }

    /// What fits on an option tile, about 50 pt wide in the image ring.
    var shortLabel: String {
        switch self {
        case .a4:     return "A4"
        case .letter: return L("Letter")
        case .a5:     return "A5"
        case .fit:    return L("Image")
        }
    }

    /// The line under the short label: what the paper actually is.
    var meaning: String? {
        switch self {
        case .a4:     return nil
        case .letter: return L("US size")
        case .a5:     return L("half A4")
        case .fit:    return L("no margin")
        }
    }
}

/// What a text document can be rewritten as, using AppKit's own readers and
/// writers. No external binary, no Word installed.
enum TextOut: String {
    case txt, rtf, html, docx

    var ext: String { rawValue }

    var documentType: NSAttributedString.DocumentType {
        switch self {
        case .txt:  return .plain
        case .rtf:  return .rtf
        case .html: return .html
        case .docx: return .officeOpenXML
        }
    }
}

/// PDF in and out. Everything here is CoreGraphics, PDFKit and AppKit's text
/// system, so nothing needs ffmpeg and nothing needs Word.
enum PDFJobs {

    /// Extensions AppKit's text system can read into an attributed string.
    static let documentExtensions: Set<String> = [
        "docx", "doc", "rtf", "rtfd", "odt", "txt", "text", "md", "html", "htm", "webarchive"
    ]

    /// Whether this build of AppKit can actually write the format. Probed once
    /// on a one-word string, because a petal that cannot work should be greyed
    /// out rather than fail on release.
    static func canWrite(_ format: TextOut) -> Bool {
        let probe = NSAttributedString(string: "x")
        return (try? probe.data(
            from: NSRange(location: 0, length: 1),
            documentAttributes: [.documentType: format.documentType])) != nil
    }

    // MARK: - Images to PDF

    /// All the dragged images into one PDF, one page each. On a named paper the
    /// page follows the image's own orientation, so a landscape photo does not
    /// end up letterboxed inside a portrait page.
    static func imagesToPDF(_ urls: [URL], paper: Paper, to output: URL) -> URL? {
        var first = CGRect(origin: .zero, size: paper.size ?? CGSize(width: 612, height: 792))
        guard let context = CGContext(output as CFURL, mediaBox: &first, nil) else { return nil }

        var pages = 0
        for url in urls {
            guard let image = pageImage(url) else { continue }
            let pixel = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))

            let page: CGRect
            let frame: CGRect
            if let sheet = paper.size {
                page = CGRect(origin: .zero, size: oriented(sheet, like: pixel))
                frame = fit(pixel, inside: page)
            } else {
                page = CGRect(origin: .zero, size: pixel)
                frame = page
            }

            context.beginPDFPage(pageInfo(for: page))
            context.draw(image, in: frame)
            context.endPDFPage()
            pages += 1
        }

        guard pages > 0 else {
            context.closePDF()
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        context.closePDF()
        return output
    }

    /// The same PDF, encoded into memory, so the wheel can show an exact size
    /// before the mouse is released instead of a guess.
    static func imagesToPDFSize(_ urls: [URL], paper: Paper) -> Int? {
        let buffer = NSMutableData()
        guard let consumer = CGDataConsumer(data: buffer) else { return nil }
        var box = CGRect(origin: .zero,
                         size: paper.size ?? CGSize(width: 612, height: 792))
        guard let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return nil
        }
        var pages = 0
        for url in urls {
            guard let image = pageImage(url) else { continue }
            let pixel = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
            let page: CGRect
            let frame: CGRect
            if let sheet = paper.size {
                page = CGRect(origin: .zero, size: oriented(sheet, like: pixel))
                frame = fit(pixel, inside: page)
            } else {
                page = CGRect(origin: .zero, size: pixel)
                frame = page
            }
            context.beginPDFPage(pageInfo(for: page))
            context.draw(image, in: frame)
            context.endPDFPage()
            pages += 1
        }
        guard pages > 0 else { return nil }
        context.closePDF()
        return buffer.length
    }

    // MARK: - Text document to PDF

    /// Word, RTF, ODT, HTML or plain text, laid out by AppKit's text system.
    /// It is AppKit's reading of the file, not Word's: text, styles and simple
    /// tables come through, floating objects and exotic layout do not.
    @MainActor
    static func documentToPDF(_ url: URL, paper: Paper, to output: URL) -> URL? {
        let styles = documentStyles(url)
        guard let text = readDocument(url, styles: styles), text.length > 0 else { return nil }

        var sheet = paper.size ?? CGSize(width: 595.276, height: 841.890)
        // A Word page keeps its orientation; the paper chosen sets the size.
        if styles?.landscape == true { sheet = CGSize(width: sheet.height, height: sheet.width) }
        // A Word document brings its own margins; anything else gets 0.75 inch.
        let inset = styles?.margins ?? NSEdgeInsets(top: 54, left: 54, bottom: 54, right: 54)
        let frame = CGSize(width: sheet.width - inset.left - inset.right,
                           height: sheet.height - inset.top - inset.bottom)

        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)

        // One container per page. The glyph count guard stops a container that
        // can fit nothing from looping for ever on a page that is too small.
        var containers: [NSTextContainer] = []
        while true {
            let container = NSTextContainer(size: frame)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            containers.append(container)
            let laid = layout.glyphRange(for: container)
            if NSMaxRange(laid) >= layout.numberOfGlyphs { break }
            if laid.length == 0 || containers.count >= 2_000 { break }
        }

        var box = CGRect(origin: .zero, size: sheet)
        guard let context = CGContext(output as CFURL, mediaBox: &box, nil) else { return nil }

        for (index, container) in containers.enumerated() {
            let range = layout.glyphRange(for: container)
            context.beginPDFPage(nil)
            context.saveGState()
            // The text system draws top-down; PDF counts from the bottom.
            context.translateBy(x: 0, y: sheet.height)
            context.scaleBy(x: 1, y: -1)

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            let origin = CGPoint(x: inset.left, y: inset.top)
            layout.drawBackground(forGlyphRange: range, at: origin)
            layout.drawGlyphs(forGlyphRange: range, at: origin)
            styles?.drawBands(page: index + 1, of: containers.count, sheet: sheet, inset: inset)
            NSGraphicsContext.restoreGraphicsState()

            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return output
    }

    /// Rewrites a text document as another text format.
    @MainActor
    static func documentToText(_ url: URL, format: TextOut, to output: URL) -> URL? {
        guard let text = readDocument(url) else { return nil }
        guard let data = try? text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: format.documentType]) else { return nil }
        return (try? data.write(to: output)) == nil ? nil : output
    }

    /// The words of a document, without its layout: what gets read aloud.
    @MainActor
    static func plainText(_ url: URL) -> String? {
        readDocument(url)?.string
    }

    /// AppKit guesses the format from the file. Plain text that it refuses
    /// (an unusual encoding, say) is retried by hand before giving up.
    @MainActor
    private static func readDocument(_ url: URL,
                                     styles: DocxStyles?? = nil) -> NSAttributedString? {
        let ext = url.pathExtension.lowercased()
        if ext == "md" || ext == "markdown",
           let data = try? Data(contentsOf: url),
           let source = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
           let text = MarkdownText.render(source) {
            return text
        }
        if let text = try? NSAttributedString(
            url: url,
            options: [.documentType: autoDocumentType(url)].compactMapValues { $0 },
            documentAttributes: nil) {
            return (styles ?? documentStyles(url))?.apply(to: text) ?? text
        }
        if let text = try? NSAttributedString(url: url, options: [:],
                                              documentAttributes: nil) {
            return text
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Last resort: Latin-1 decodes any byte sequence, so this always lands
        // on something readable rather than on nothing.
        guard let raw = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1) else { return nil }
        return NSAttributedString(string: raw, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.black
        ])
    }

    /// What AppKit's reader loses from a Word or OpenDocument file.
    private static func documentStyles(_ url: URL) -> DocxStyles? {
        switch url.pathExtension.lowercased() {
        case "docx": return DocxStyles.read(url)
        case "odt":  return DocxStyles.readODT(url)
        default:     return nil
        }
    }

    /// Only forced where the extension is unambiguous; otherwise AppKit sniffs.
    private static func autoDocumentType(_ url: URL) -> NSAttributedString.DocumentType? {
        switch url.pathExtension.lowercased() {
        case "docx":          return .officeOpenXML
        case "doc":           return .docFormat
        case "rtf":           return .rtf
        case "odt":           return .openDocument
        case "html", "htm":   return .html
        case "txt", "text", "md", "markdown": return .plain
        default:              return nil
        }
    }

    // MARK: - PDF out

    /// Every page as a still. Pages are numbered so they sort correctly.
    static func pdfToImages(_ url: URL, type: ImageType, dpi: Int,
                            onlyFirst: Bool = false) -> [URL] {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return [] }
        let base = url.deletingPathExtension().lastPathComponent
        let folder = url.deletingLastPathComponent()
        var written: [URL] = []
        let last = onlyFirst ? 1 : document.pageCount

        for index in 0..<last {
            guard let page = document.page(at: index),
                  let image = rasterize(page, dpi: dpi) else { continue }
            let name = String(format: "%@-%03d", base, index + 1)
            let output = Converter.output(in: folder, base: name, ext: type.ext)
            guard let destination = CGImageDestinationCreateWithURL(
                output as CFURL, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, [
                kCGImageDestinationLossyCompressionQuality: 0.85
            ] as CFDictionary)
            if CGImageDestinationFinalize(destination) { written.append(output) }
        }
        return written
    }

    /// Rasterises every page at a fixed resolution and re-wraps them as JPEG
    /// pages. Blunt, but it is the one thing that reliably shrinks a PDF full
    /// of scans, and it never silently drops text-only pages' legibility at
    /// 150 dpi or more.
    static func compressPDF(_ url: URL, dpi: Int, quality: Double, to output: URL) -> URL? {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(output as CFURL, mediaBox: &box, nil) else { return nil }

        var pages = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index),
                  let raster = rasterize(page, dpi: dpi),
                  let jpeg = reencode(raster, quality: quality) else { continue }
            let size = displaySize(page)
            let rect = CGRect(origin: .zero, size: size)
            context.beginPDFPage(pageInfo(for: rect))
            context.draw(jpeg, in: rect)
            context.endPDFPage()
            pages += 1
        }

        guard pages > 0 else {
            context.closePDF()
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        context.closePDF()
        return output
    }

    /// What Preview's "Reduce File Size" does, with our own numbers: a Quartz
    /// filter that re-encodes the pictures inside as JPEG and brings them down
    /// to `dpi`. Text, vectors, links and the outline are written back as they
    /// were -- the document stays a document, selectable and searchable.
    ///
    /// PDFKit's own write options (`saveImagesAsJPEG`, `optimizeImagesForScreen`,
    /// macOS 13.4) were tried first and measured: on an existing PDF they
    /// change nothing, 4.1 MB in, 4.1 MB out. The filter took the same file to
    /// 280 KB. It is passed through the "QuartzFilter" write option, which
    /// PDFKit honours but does not document; the self-test weighs the result,
    /// so a macOS that stops honouring it fails there, not silently here.
    ///
    /// On a PDF with no pictures it gains nothing, which is why the caller
    /// weighs the result before keeping it.
    static func lightenPDF(_ url: URL, dpi: Int, quality: Double, to output: URL) -> URL? {
        guard let document = PDFDocument(url: url), document.pageCount > 0,
              // An encrypted PDF would be written back decrypted, or not at all.
              !document.isEncrypted,
              let filter = QuartzFilter(properties: [
                  "Name": "Myosotis",
                  "FilterType": 1,
                  "Domains": ["Applications": true],
                  "FilterData": ["ColorSettings": ["ImageSettings": [
                      "ImageCompression": "ImageJPEGCompress",
                      "Compression Quality": quality,
                      "ImageScaleSettings": [
                          "ImageResolution": dpi,
                          "ImageScaleInterpolate": true,
                          "ImageSizeMin": 0,
                          "ImageSizeMax": 10_000,
                      ],
                  ]]],
              ])
        else { return nil }
        let options = [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter]
        guard document.write(to: output, withOptions: options) else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        return output
    }

    static func mergePDFs(_ urls: [URL], to output: URL) -> URL? {
        let merged = PDFDocument()
        var index = 0
        for url in urls {
            guard let document = PDFDocument(url: url) else { continue }
            for page in 0..<document.pageCount {
                guard let copy = document.page(at: page)?.copy() as? PDFPage else { continue }
                merged.insert(copy, at: index)
                index += 1
            }
        }
        guard index > 0, merged.write(to: output) else { return nil }
        return output
    }

    static func pdfText(_ url: URL, to output: URL) -> URL? {
        guard let document = PDFDocument(url: url),
              let text = document.string, !text.isEmpty else { return nil }
        return (try? text.write(to: output, atomically: true, encoding: .utf8)) == nil
            ? nil : output
    }

    static func pageCount(_ url: URL) -> Int? {
        PDFDocument(url: url)?.pageCount
    }

    // MARK: - Helpers

    /// A page as it is meant to be seen: a /Rotate of 90° swaps the sides.
    private static func displaySize(_ page: PDFPage) -> CGSize {
        let bounds = page.bounds(for: .mediaBox)
        return page.rotation % 180 == 0
            ? bounds.size
            : CGSize(width: bounds.height, height: bounds.width)
    }

    private static func rasterize(_ page: PDFPage, dpi: Int) -> CGImage? {
        let size = displaySize(page)
        let scale = CGFloat(dpi) / 72
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, width * height < 240_000_000 else { return nil }

        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        // A PDF page has no background of its own; without this, text would be
        // drawn onto black.
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }

    private static func reencode(_ image: CGImage, quality: Double) -> CGImage? {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: quality
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithData(buffer, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Orientation-corrected, because a phone photo stores its rotation in EXIF
    /// and a PDF page has no EXIF to carry it.
    /// The image as it goes on the page: a photo in JPEG.
    ///
    /// A decoded image drawn into a PDF is stored losslessly, pixel for
    /// pixel. An iPhone HEIF of 2 MB came out as a 25 MB PDF that way. A PDF
    /// cannot hold HEIF at all, so some growth is unavoidable, but JPEG at
    /// 0.9 brings it back to 2-3 times the HEIF instead of forty. CoreGraphics
    /// writes a JPEG-backed image into the PDF as it is (DCTDecode), colour
    /// profile included -- Display P3 stays P3.
    ///
    /// An image with transparency is left lossless: JPEG has no alpha, and a
    /// cut-out logo is not a photo.
    private static func pageImage(_ url: URL) -> CGImage? {
        guard let image = loadImage(url) else { return nil }
        guard !hasTransparency(url, decoded: image) else { return image }
        return jpegBacked(image) ?? image
    }

    static let photoQuality: CGFloat = 0.9

    /// Asked of the file, not of the decoded image: ImageIO decodes a HEIF
    /// photo with an alpha channel it never uses, so the decoded image says
    /// « transparent » for every iPhone picture. What the file declares
    /// wins; failing that, a photo format is taken as opaque.
    static func hasTransparency(_ url: URL, decoded image: CGImage) -> Bool {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any]
            if let declared = properties?[kCGImagePropertyHasAlpha] as? Bool {
                return declared
            }
            if let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
               [UTType.jpeg, .heic, .heif, .rawImage].contains(where: type.conforms(to:)) {
                return false
            }
        }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    static func jpegBacked(_ image: CGImage) -> CGImage? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: photoQuality]
                                    as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let source = CGImageSourceCreateWithData(data, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 10_000
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Turns the sheet to match the image, so a landscape photo is not
    /// letterboxed into a portrait page.
    private static func oriented(_ sheet: CGSize, like content: CGSize) -> CGSize {
        let long = max(sheet.width, sheet.height)
        let short = min(sheet.width, sheet.height)
        return content.width > content.height
            ? CGSize(width: long, height: short)
            : CGSize(width: short, height: long)
    }

    private static func fit(_ content: CGSize, inside page: CGRect) -> CGRect {
        let scale = min(page.width / content.width, page.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: page.midX - size.width / 2,
                      y: page.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// kCGPDFContextMediaBox wants the rect as raw bytes, not an NSValue.
    private static func pageInfo(for box: CGRect) -> CFDictionary {
        var rect = box
        let data = withUnsafeBytes(of: &rect) { Data($0) } as CFData
        return [kCGPDFContextMediaBox as String: data] as CFDictionary
    }
}
