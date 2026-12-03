import Foundation

/// An image sequence seen as one shot: EXR and DPX frames belong to a take,
/// not to themselves.
struct FrameSequence {

    /// Extensions that make a drag a sequence rather than a lone image.
    static let extensions: Set<String> = ["exr", "dpx"]

    let directory: URL
    /// Everything before the frame number: "shot_", "render.", "plate-".
    let prefix: String
    let ext: String
    let padding: Int
    let frames: [Int]
    let urls: [URL]

    var count: Int { urls.count }
    var firstFrame: Int { frames.first ?? 0 }
    var lastFrame: Int { frames.last ?? 0 }

    /// Frame numbers between the first and the last that are not on disk.
    var missing: [Int] {
        guard let low = frames.first, let high = frames.last else { return [] }
        let present = Set(frames)
        return (low...high).filter { !present.contains($0) }
    }

    var pattern: String {
        "\(prefix)\(String(repeating: "#", count: padding)).\(ext)"
    }

    /// ffmpeg wants a printf pattern.
    ///
    /// A "%" in the prefix is a real possibility -- "rendu 50%_0001.exr" is a
    /// name a person types -- and ffmpeg would read it as a conversion of its
    /// own, then look for a file that does not exist. Doubling it is how printf
    /// is told to mean the character.
    var printfPattern: String {
        let escaped = prefix.replacingOccurrences(of: "%", with: "%%")
        return "\(escaped)%0\(padding)d.\(ext)"
    }

    /// Stem for the files this sequence produces, without the trailing separator.
    var baseName: String {
        var name = prefix
        while let last = name.last, last == "_" || last == "." || last == "-" || last == " " {
            name.removeLast()
        }
        return name.isEmpty ? "sequence" : name
    }

    /// A representative file, so Converter can place outputs beside the frames.
    var anchor: URL {
        directory.appendingPathComponent("\(baseName).\(ext)")
    }

    var isNativelyReadable: Bool { ext == "exr" }

    // MARK: - Detection

    static func detect(from urls: [URL]) -> FrameSequence? {
        guard let first = urls.first else { return nil }

        if (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return detectInDirectory(first)
        }

        let ext = first.pathExtension.lowercased()
        guard extensions.contains(ext) else { return nil }

        // An explicit multi-frame selection is taken at face value.
        let dragged = urls.filter { $0.pathExtension.lowercased() == ext }
        if dragged.count > 1, let built = build(from: dragged) { return built }

        // A single frame stands for the whole shot: pull in its siblings.
        guard let info = parse(first) else { return build(from: [first]) }
        let directory = first.deletingLastPathComponent()
        let siblings = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        let matches = siblings.filter { url in
            guard url.pathExtension.lowercased() == ext, let other = parse(url) else { return false }
            return other.prefix == info.prefix && other.padding == info.padding
        }
        return build(from: matches.isEmpty ? [first] : matches)
    }

    private static func detectInDirectory(_ directory: URL) -> FrameSequence? {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        var groups: [String: [URL]] = [:]
        for url in contents {
            let ext = url.pathExtension.lowercased()
            guard extensions.contains(ext), let info = parse(url) else { continue }
            groups["\(info.prefix)|\(info.padding)|\(ext)", default: []].append(url)
        }
        guard let biggest = groups.values.max(by: { $0.count < $1.count }) else { return nil }
        return build(from: biggest)
    }

    private static func build(from urls: [URL]) -> FrameSequence? {
        guard let first = urls.first, let info = parse(first) else { return nil }
        let ext = first.pathExtension.lowercased()

        var pairs: [(Int, URL)] = []
        for url in urls {
            guard url.pathExtension.lowercased() == ext, let other = parse(url),
                  other.prefix == info.prefix, other.padding == info.padding else { continue }
            pairs.append((other.number, url))
        }
        guard !pairs.isEmpty else { return nil }
        pairs.sort { $0.0 < $1.0 }

        return FrameSequence(directory: first.deletingLastPathComponent(),
                             prefix: info.prefix,
                             ext: ext,
                             padding: info.padding,
                             frames: pairs.map(\.0),
                             urls: pairs.map(\.1))
    }

    /// Splits "shot_0042" into ("shot_", 42, 4).
    private static func parse(_ url: URL) -> (prefix: String, number: Int, padding: Int)? {
        let stem = Array(url.deletingPathExtension().lastPathComponent)
        var cut = stem.count
        while cut > 0, stem[cut - 1].isNumber { cut -= 1 }
        guard cut < stem.count else { return nil }
        let digits = String(stem[cut...])
        guard let number = Int(digits) else { return nil }
        return (String(stem[..<cut]), number, digits.count)
    }
}
