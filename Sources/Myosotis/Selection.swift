import Foundation

/// What was dragged, read as a whole.
///
/// The first file used to decide for all of them: one PDF ahead of nine photos
/// opened the PDF wheel, and the photos failed one after the other. And a
/// folder is not a file: it opened the image wheel, where every petal failed.
struct Selection {
    /// Exactly what was dragged.
    let original: [URL]
    /// What a conversion works on: the files of the most common kind, with
    /// folders replaced by what they hold.
    let files: [URL]
    let kind: MediaKind
    /// Files of another kind, which a conversion leaves alone.
    let leftAside: Int

    static func of(_ urls: [URL]) -> Selection {
        var candidates: [(url: URL, kind: MediaKind)] = []
        for url in urls {
            let kind = MediaKind.of(url)
            // A folder of EXR frames is already one shot: `.sequence`.
            if kind == .other, let inside = contents(of: url) {
                candidates += inside.map { ($0, MediaKind.of($0)) }
            } else {
                candidates.append((url, kind))
            }
        }

        // The most common kind wins, the earliest one on a tie. A raw file
        // goes through the same petals as an image, so they count together.
        var tally: [MediaKind: (count: Int, first: Int)] = [:]
        for (index, item) in candidates.enumerated() where item.kind != .other {
            tally[family(item.kind), default: (0, index)].count += 1
        }
        guard let winner = tally.max(by: {
            ($0.value.count, -$0.value.first) < ($1.value.count, -$1.value.first)
        })?.key else {
            return Selection(original: urls, files: urls, kind: .other, leftAside: 0)
        }

        let kept = candidates.filter { family($0.kind) == winner }
        // Only raw files: their own wheel. Any plain image among them: images.
        let kind = kept.allSatisfy { $0.kind == .raw } ? .raw : winner
        return Selection(original: urls, files: kept.map(\.url), kind: kind,
                         leftAside: candidates.count - kept.count)
    }

    /// ZIP, Move, Copy take what was dragged, folders included. A conversion
    /// takes the files it can read.
    func targets(for petal: Petal) -> [URL] {
        petal.action.takesWholeSelection ? original : files
    }

    private static func family(_ kind: MediaKind) -> MediaKind {
        kind == .raw ? .image : kind
    }

    /// The files directly inside a folder, in name order, or nil when it is not
    /// one to open. Not the subfolders: converting a whole tree is more than
    /// one gesture should do. An app or an .rtfd is a folder only on paper.
    private static func contents(of url: URL) -> [URL]? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              values.isDirectory == true, values.isPackage != true else { return nil }
        let inside = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey, .contentTypeKey],
            options: [.skipsHiddenFiles])) ?? []
        return inside
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
                      == .orderedAscending }
    }
}

extension PetalAction {
    /// Whether the petal handles what was dragged as it is, whatever it is.
    var takesWholeSelection: Bool {
        switch self {
        case .copyPath, .copyFile, .zip, .reveal, .airDrop, .moveTo, .terminal, .shelve:
            return true
        default:
            return false
        }
    }

    /// Whether the petal reads one shot. The GIF does too, when it is handed
    /// folders: a folder reaches a conversion only as a shot.
    var isSequence: Bool {
        switch self {
        case .sequenceMovie, .sequenceStills, .sequenceFirstFrame, .sequenceContactSheet,
             .sequenceReport, .sequenceFFmpeg, .animatedGIF:
            return true
        default:
            return false
        }
    }
}
