import Foundation

/// Unpacking, with the tools already on the system: ditto for zip, because it
/// keeps resource forks, and tar for everything tar-shaped.
enum Archives {

    /// Only what can actually be unpacked here. A lone .gz or .bz2 is not an
    /// archive, so it counts only when it wraps a tar.
    static func handles(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ["zip", "tar", "tgz", "tbz", "txz"].contains(ext) { return true }
        guard ["gz", "bz2", "xz"].contains(ext) else { return false }
        return url.deletingPathExtension().pathExtension.lowercased() == "tar"
    }

    private static func isZip(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip"
    }

    /// The archive's own name, minus every compression suffix.
    private static func stem(_ url: URL) -> String {
        var name = url.deletingPathExtension()
        if name.pathExtension.lowercased() == "tar" { name = name.deletingPathExtension() }
        let base = name.lastPathComponent
        return base.isEmpty ? "archive" : base
    }

    /// What came of an extraction. `tooBig` is its own answer and not a
    /// failure: the user has to be told that it was stopped on purpose.
    enum Extraction {
        case ok(folder: URL, count: Int)
        case tooBig
        case failed
    }

    /// Never less than this, so an ordinary small archive is never refused.
    private static let floorBytes: Int64 = 2_000_000_000
    /// How many times its own size an archive may unpack to.
    ///
    /// Real archives sit in the single or low double digits; text compresses
    /// around 3-5x, already-compressed media barely at all. A zip bomb is the
    /// other end of the scale -- 42.zip is 42 KB and unpacks to 4.5 PB, a ratio
    /// of 10^11 -- so there is a lot of room between the two to draw a line.
    private static let maxRatio: Int64 = 200
    /// A bomb can also be a million empty files rather than one huge one.
    private static let maxFiles = 200_000

    /// The most an archive of `bytes` may unpack to before it is stopped.
    static func unpackLimit(forArchiveOf bytes: Int64) -> Int64 {
        max(floorBytes, bytes * maxRatio)
    }

    /// Unpacks into a new folder beside the archive, never over anything.
    ///
    /// The archive is not trusted. Nothing says how much is inside until it is
    /// out, and `ditto`/`tar` will happily fill the disk, so the destination is
    /// weighed while they run and they are stopped the moment it goes past what
    /// the archive's own size could honestly justify.
    static func extract(_ url: URL, to parent: URL) -> Extraction {
        let folder = uniqueFolder(in: parent, named: stem(url))
        do {
            try FileManager.default.createDirectory(at: folder,
                                                    withIntermediateDirectories: true)
        } catch { return .failed }

        let archiveSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            .map(Int64.init) ?? 0
        let limit = unpackLimit(forArchiveOf: archiveSize)

        let process = Process()
        if isZip(url) {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", url.path, folder.path]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-xf", url.path, "-C", folder.path]
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        var refused = false
        do {
            try process.run()
            // Polled on this thread rather than from a timer: `waitUntilExit`
            // blocked here anyway, and a background watchdog would have to
            // carry a Process across threads for no gain.
            //
            // The gap grows as the extraction goes on, because weighing is not
            // free: a folder of fifty thousand files costs a full walk each
            // time. A bomb fills the disk in the first seconds, so the early
            // checks are the ones that matter; a long honest extraction is
            // looked at every couple of seconds and barely feels it.
            var gap = 0.2
            while process.isRunning {
                Thread.sleep(forTimeInterval: gap)
                gap = min(gap * 1.6, 2.0)
                let (bytes, files) = weigh(folder, stopAt: limit)
                if bytes > limit || files > maxFiles {
                    refused = true
                    process.terminate()
                    break
                }
            }
            process.waitUntilExit()
            if refused {
                try? FileManager.default.removeItem(at: folder)
                return .tooBig
            }
            guard process.terminationStatus == 0 else {
                try? FileManager.default.removeItem(at: folder)
                return .failed
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return .failed
        }

        // A last weigh-in, for an archive small enough to finish between two
        // polls.
        let (bytes, files) = weigh(folder, stopAt: limit)
        if bytes > limit || files > maxFiles {
            try? FileManager.default.removeItem(at: folder)
            return .tooBig
        }

        pruneEscapingLinks(in: folder)

        let count = FileManager.default
            .enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile)
                      == true }
            .count ?? 0
        return .ok(folder: folder, count: count)
    }

    /// Bytes and file count under `folder`, giving up as soon as the answer is
    /// already past `stopAt` -- weighing a bomb to the last byte would take as
    /// long as letting it finish.
    private static func weigh(_ folder: URL, stopAt: Int64) -> (bytes: Int64, files: Int) {
        guard let walk = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsPackageDescendants]) else { return (0, 0) }
        var bytes: Int64 = 0
        var files = 0
        for case let item as URL in walk {
            files += 1
            let values = try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey,
                                                            .fileSizeKey])
            bytes += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            if bytes > stopAt || files > maxFiles { break }
        }
        return (bytes, files)
    }

    /// Drops any symbolic link that points outside the folder it was unpacked
    /// into. `tar` keeps links as it finds them, and a link called `notes`
    /// aimed at `~/.ssh` would turn "open the extracted folder" into a door to
    /// somewhere else. Nothing legitimate in an archive needs to leave it.
    private static func pruneEscapingLinks(in folder: URL) {
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path
        guard let walk = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsPackageDescendants]) else { return }
        for case let item as URL in walk {
            guard (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink)
                    == true else { continue }
            let target = item.resolvingSymlinksInPath().standardizedFileURL.path
            if target == root || target.hasPrefix(root + "/") { continue }
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// What is inside, without unpacking it.
    static func list(_ url: URL) -> [String]? {
        let process = Process()
        if isZip(url) {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = ["-Z1", url.path]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-tf", url.path]
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return text.split(separator: "\n").map(String.init)
                .filter { !$0.hasSuffix("/") }
        } catch { return nil }
    }

    private static func uniqueFolder(in parent: URL, named base: String) -> URL {
        var candidate = parent.appendingPathComponent(base)
        var n = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(base) (\(n))")
            n += 1
        }
        return candidate
    }
}
