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

    /// Unpacks into a new folder beside the archive, never over anything.
    static func extract(_ url: URL, to parent: URL) -> (folder: URL, count: Int)? {
        let folder = uniqueFolder(in: parent, named: stem(url))
        do {
            try FileManager.default.createDirectory(at: folder,
                                                    withIntermediateDirectories: true)
        } catch { return nil }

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
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                try? FileManager.default.removeItem(at: folder)
                return nil
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }

        let count = FileManager.default
            .enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile)
                      == true }
            .count ?? 0
        return (folder, count)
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
