import AppKit
import OSLog

/// Updates, pulled from the project's GitHub releases.
///
/// The security of this rests on one line: a downloaded build is installed only
/// if its code signature is the very certificate this app was signed with. A
/// tampered or substituted zip fails that check and is thrown away. Nothing
/// else about the transport is trusted.
enum Updater {

    static let repository = "jmedevbeck/myosotis-mac"

    /// `codesign -d -r-` on a build signed by tools/make-signing-identity.sh.
    /// Hard-coded on purpose: asking the running app for its own requirement
    /// would let a replaced app vouch for its replacement.
    static let requirement =
        "identifier \"dev.local.myosotis\" and certificate leaf = H\"c48bc5fcf1751ef5348f839d7ae4a643ae5a2380\""

    static let log = Logger(subsystem: "dev.local.myosotis", category: "update")

    struct Release: Equatable {
        let version: String
        let download: URL
        let page: URL
    }

    /// nil outside a bundle -- `--selftest` runs the bare executable, and an
    /// app with no version must never decide that everything is newer.
    static var currentVersion: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// "1.2.10" is newer than "1.2.9", which string comparison gets wrong.
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        let a = parts(candidate), b = parts(installed)
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    private static func parts(_ version: String) -> [Int] {
        version.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            .split(separator: ".")
            .map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }

    /// Pulls the release out of GitHub's JSON. Separate from the network call
    /// so the self-test can feed it a recorded answer.
    static func release(fromJSON data: Data) -> Release? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = root["tag_name"] as? String,
              let pageText = root["html_url"] as? String,
              let page = URL(string: pageText),
              let assets = root["assets"] as? [[String: Any]]
        else { return nil }
        if root["draft"] as? Bool == true { return nil }
        let version = String(tag.drop { $0 == "v" || $0 == "V" })
        guard !version.isEmpty else { return nil }

        // The zip, not the source tarballs GitHub adds to every release.
        for asset in assets {
            guard let name = asset["name"] as? String,
                  name.hasSuffix(".zip"),
                  let text = asset["browser_download_url"] as? String,
                  let url = URL(string: text)
            else { continue }
            return Release(version: version, download: url, page: page)
        }
        return nil
    }

    // MARK: - What the update brings

    /// One version's section of CHANGELOG.md, as written there.
    struct Note: Equatable {
        let version: String
        let text: String
    }

    /// Every section strictly after `installed` and up to `latest`, newest
    /// first -- the versions skipped in between included, published or not.
    /// The changelog is the one place that has them all: a GitHub release
    /// exists for only a few, and its body is mostly how to install.
    static func notes(fromChangelog changelog: String,
                      after installed: String, upTo latest: String) -> [Note] {
        var notes: [Note] = []
        var version: String?
        var body: [Substring] = []

        func close() {
            guard let version else { return }
            var lines = body
            while let last = lines.last,
                  last.trimmingCharacters(in: .whitespaces).isEmpty || last.hasPrefix("---") {
                lines.removeLast()
            }
            while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.removeFirst()
            }
            if isNewer(version, than: installed), !isNewer(version, than: latest) {
                notes.append(Note(version: version, text: lines.joined(separator: "\n")))
            }
        }

        for line in changelog.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("## ") else {
                body.append(line)
                continue
            }
            close()
            body = []
            // "## 0.14.4 — build 25 · …": a version heading starts with a digit.
            // "## Pas encore publié" and "## L'audit…" are not versions.
            let first = line.dropFirst(3).split(separator: " ").first.map(String.init) ?? ""
            version = first.first?.isNumber == true ? first : nil
        }
        close()
        return notes
    }

    /// The changelog as it stands at the release's own tag, so what is shown
    /// is what that build contains. Same host as the release check, nothing
    /// sent but the product name. Empty on any failure: the notes are a
    /// courtesy, never a reason not to offer the update.
    static func notes(for release: Release) async -> [Note] {
        guard let installed = currentVersion,
              let url = URL(string:
                "https://api.github.com/repos/\(repository)/contents/CHANGELOG.md?ref=v\(release.version)")
        else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github.raw", forHTTPHeaderField: "Accept")
        request.setValue("Myosotis/\(installed)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8)
        else { return [] }
        return notes(fromChangelog: text, after: installed, upTo: release.version)
    }

    enum Failure: Error {
        case offline
        case noRelease
        /// The build downloaded is not signed by this project's certificate.
        case notOurs
        case install(String)
    }

    static func latest() async -> Result<Release?, Failure> {
        guard let installed = currentVersion else { return .success(nil) }
        guard let api = URL(string:
            "https://api.github.com/repos/\(repository)/releases/latest")
        else { return .failure(.noRelease) }

        var request = URLRequest(url: api)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // A plain product name. Nothing about the machine or whoever runs it.
        request.setValue("Myosotis/\(installed)", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request)
        else { return .failure(.offline) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            // 404 while the repository has no release yet is normal, not a fault.
            return .success(nil)
        }
        guard let release = release(fromJSON: data) else { return .success(nil) }
        return .success(isNewer(release.version, than: installed) ? release : nil)
    }

    /// Downloads, checks the signature, and stages the new app **beside** the
    /// installed one. Returns where it staged it; swapping happens on the way
    /// out.
    ///
    /// Beside, and not in the temporary directory, for a concrete reason: the
    /// temporary directory is usually on another volume, where a rename is not
    /// a rename at all but a copy, and a copy that drops an extended attribute
    /// breaks the signature of the bundle about to be installed. Staged on the
    /// same volume, the final swap is two true renames.
    static func stage(_ release: Release, beside installed: URL,
                      progress: @escaping @Sendable (Double) -> Void)
        -> Task<URL, Error> {
        Task.detached {
            let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("myosotis-update-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: scratch,
                                                    withIntermediateDirectories: true)

            var request = URLRequest(url: release.download)
            request.timeoutInterval = 120
            request.setValue("Myosotis/\(release.version)", forHTTPHeaderField: "User-Agent")

            // A download delegate rather than the byte stream: the stream
            // yields one byte at a time, which is millions of awaits for a
            // ten-megabyte build.
            let watcher = DownloadProgress(report: progress)
            let (file, response) = try await URLSession.shared.download(for: request,
                                                                        delegate: watcher)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw Failure.offline
            }
            progress(1)

            let zip = scratch.appendingPathComponent("Myosotis.zip")
            try FileManager.default.moveItem(at: file, to: zip)

            // ditto, not unzip: it is the one that keeps a bundle's signature
            // intact, and a broken signature would fail the check below for the
            // wrong reason.
            let unpacked = scratch.appendingPathComponent("unpacked")
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])

            guard let app = try FileManager.default
                .contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" })
            else { throw Failure.install("no app in the archive") }

            // The gate. Only a build signed with this project's own certificate
            // is allowed to replace the running one.
            do {
                try run("/usr/bin/codesign", ["--verify", "--deep", "--strict",
                                              "-R=\(requirement)", app.path])
            } catch {
                throw Failure.notOurs
            }

            // Onto the installed app's own volume, with ditto, which keeps
            // everything a signature depends on.
            let staged = installed.deletingLastPathComponent()
                .appendingPathComponent(installed.lastPathComponent + ".new")
            try? FileManager.default.removeItem(at: staged)
            try run("/usr/bin/ditto", [app.path, staged.path])
            try? FileManager.default.removeItem(at: scratch)

            // Checked again, on the copy: these are the bytes that will be
            // installed, and the first check was on bytes that no longer are.
            do {
                try run("/usr/bin/codesign", ["--verify", "--deep", "--strict",
                                              "-R=\(requirement)", staged.path])
            } catch {
                try? FileManager.default.removeItem(at: staged)
                throw Failure.notOurs
            }

            return staged
        }
    }

    /// Turns the delegate callback into the closure the panel wants.
    private final class DownloadProgress: NSObject, URLSessionDownloadDelegate,
                                          @unchecked Sendable {
        private let report: @Sendable (Double) -> Void
        init(report: @escaping @Sendable (Double) -> Void) { self.report = report }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            guard totalBytesExpectedToWrite > 0 else { return }
            report(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            // The async download() hands the file over; nothing to do here, but
            // the method is required for the delegate to be used at all.
        }
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: output, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            throw Failure.install(text.isEmpty ? tool : text)
        }
        return text
    }

    /// The swap script, kept on its own so the self-test can read it.
    ///
    /// Nothing is interpolated into it any more. A path holding a double quote,
    /// a `$` or a backtick -- all legal in a file name, and a volume called
    /// `Jules "DEV"` is enough -- used to land inside the quotes and be read as
    /// shell syntax. The three values now arrive as arguments, where bash gives
    /// them no meaning at all.
    ///
    /// And the swap can be undone. Before, `set -e` on a failed second `mv`
    /// left the app sitting at `.old`, with nothing where it belongs and no way
    /// back: the user was left with no app at all.
    static func swapScript() -> String {
        """
            #!/bin/bash
            set -e
            pid=$1
            installed=$2
            staged=$3
            while kill -0 "$pid" 2>/dev/null; do
              sleep 0.2
            done
            rm -rf "$installed.old"
            mv "$installed" "$installed.old"
            if ! mv "$staged" "$installed"; then
              mv "$installed.old" "$installed"
              exit 1
            fi
            rm -rf "$installed.old"
            open "$installed"
            rm -f "$0"
            """
    }

    /// Hands the swap to a small script and leaves: a bundle cannot replace
    /// itself while its own executable is running out of it.
    ///
    /// The script waits for this process to go, moves the old app aside, moves
    /// the staged one in, and opens it. Both moves are renames on one volume,
    /// so the window where neither is in place is as short as it can be.
    static func swapAndRelaunch(staged: URL, installed: URL) throws {
        let script = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("myosotis-swap-\(UUID().uuidString).sh")
        let text = swapScript()
        try text.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: script.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path,
                             String(ProcessInfo.processInfo.processIdentifier),
                             installed.path,
                             staged.path]
        try process.run()
    }
}
