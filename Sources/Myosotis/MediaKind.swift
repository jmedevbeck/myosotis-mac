import Foundation
import UniformTypeIdentifiers

/// Which ring to show depends on what is being dragged.
/// Raw-valued so that the last action can be written to disk and read back
/// against the kind it was meant for.
enum MediaKind: String {
    case image
    case video
    case audio
    case sequence
    /// Word, RTF, ODT, Markdown or plain text: readable by AppKit's text system.
    case document
    /// A drawing rather than a grid of pixels. Its own kind because the
    /// question it raises is one no bitmap raises: *at what size?* An SVG has
    /// no resolution, only proportions, so the ring asks.
    case vector
    /// A page with a layout. Its own kind and not a document, because the two
    /// want opposite things: a document wants its text pulled out, a page wants
    /// to be *seen* -- and only a browser engine can show it as written.
    case web
    case pdf
    /// A table or a payload: CSV, TSV, JSON. Its own kind because the text
    /// ring would treat it as prose, and the point of these files is their
    /// structure.
    case data
    /// A camera raw file. macOS reads 29 of them, so this is a routing job.
    case raw
    case archive
    case other

    var label: String {
        switch self {
        case .image:    return L("image")
        case .video:    return L("video")
        case .audio:    return L("audio")
        case .sequence: return L("sequence")
        case .document: return L("document")
        case .web:      return L("web page")
        case .vector:   return L("vector drawing")
        case .pdf:      return "PDF"
        case .data:     return L("data")
        case .raw:     return "RAW"
        case .archive:  return L("archive")
        case .other:    return L("file")
        }
    }

    static func of(_ url: URL) -> MediaKind {
        // EXR and DPX are frames of a shot, not loose images. DPX has no declared
        // UTType on macOS, so the extension is the only reliable signal.
        if FrameSequence.extensions.contains(url.pathExtension.lowercased()) {
            return .sequence
        }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return FrameSequence.detect(from: [url]) != nil ? .sequence : .other
        }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        // Before the document check: HTML is in both lists, and the page is
        // what the user means when they drag one.
        if WebJobs.extensions.contains(ext) { return .web }
        // Before the image check, and that is the point: an SVG *is* a
        // public.image as far as the system is concerned, so it used to land in
        // the image ring where ImageIO could not read a single one of them.
        if WebJobs.vectorExtensions.contains(ext) { return .vector }
        // Before the type check: a CSV conforms to public.text, and would
        // otherwise be offered as a document to lay out on paper.
        if DataJobs.extensions.contains(ext) { return .data }
        if Archives.handles(url) { return .archive }
        if PDFJobs.documentExtensions.contains(ext) { return .document }

        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            ?? UTType(filenameExtension: url.pathExtension)
        guard let type else { return .other }
        if type.conforms(to: .pdf) { return .pdf }
        // Raw before image: every raw type also conforms to public.image.
        if type.conforms(to: .rawImage) { return .raw }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .movie) || type.conforms(to: .audiovisualContent) { return .video }
        if type.conforms(to: .image) { return .image }
        return .other
    }

    /// For a mixed selection the first file decides, as in a single-file drag.
    static func of(_ urls: [URL]) -> MediaKind {
        guard let first = urls.first else { return .other }
        return of(first)
    }
}
