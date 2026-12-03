import Foundation
import OSLog

/// A folder with a recipe stuck to it: whatever lands there gets converted.
struct WatchedFolder: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// Stored as a path. A bookmark would survive the folder being moved, but
    /// it would also silently follow it somewhere the user did not mean.
    var path: String
    var recipeID: UUID

    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
}

/// Where results land, inside the watched folder.
///
/// This subfolder is the whole reason the loop does not happen: converting in
/// place would drop a new file into the folder being watched, which would fire
/// the watcher, which would convert that, for ever.
/// The subfolder results land in. Localised, so an English user does not get a
/// French folder, which means the watcher has to ignore *every* name this has
/// ever had: a user who switches language would otherwise see the old folder's
/// contents treated as new input, for ever.
var convertedFolderName: String { L("Converted") }
let convertedFolderNames = ["Converti", "Converted"]

enum WatchedFolders {

    private static let key = "watchedFolders"

    static var all: [WatchedFolder] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let list = try? JSONDecoder().decode([WatchedFolder].self,
                                                       from: data) else { return [] }
            return list
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func add(_ folder: WatchedFolder) {
        var list = all
        // One recipe per folder: a second one would race the first over the
        // same file.
        list.removeAll { $0.path == folder.path }
        list.append(folder)
        all = list
    }

    static func remove(_ id: UUID) {
        all = all.filter { $0.id != id }
    }

    static func dropAll(using recipeID: UUID) {
        all = all.filter { $0.recipeID != recipeID }
    }

    /// Paths already dealt with, so a relaunch does not convert the folder
    /// again. Keyed by path plus size plus modification date: edit the file and
    /// it counts as new, which is what you want.
    private static let doneKey = "watchedFoldersDone"

    static func fingerprint(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey,
                                                             .contentModificationDateKey]),
              let size = values.fileSize,
              let modified = values.contentModificationDate else { return nil }
        // Symlinks resolved: FSEvents reports /private/var/… where the same
        // folder is also reachable as /var/…, and the two spellings would
        // otherwise be two different files to the handled set.
        let path = url.resolvingSymlinksInPath().path
        return "\(path)|\(size)|\(Int(modified.timeIntervalSince1970))"
    }

    /// Oldest first. An array and not a `Set`, which is the whole point: the
    /// cap below drops the front of the list, and a `Set` has no front -- its
    /// iteration order is a hash order, so the old code kept 2000 arbitrary
    /// entries while its comment promised the newest ones.
    static var handled: [String] {
        get { UserDefaults.standard.stringArray(forKey: doneKey) ?? [] }
        set {
            // Unbounded growth would mean a preferences file that only ever
            // gets bigger. The oldest entries go once it is large.
            let list = newValue.count > 2000 ? Array(newValue.suffix(2000)) : newValue
            UserDefaults.standard.set(list, forKey: doneKey)
        }
    }

    static func markHandled(_ url: URL) {
        guard let mark = fingerprint(url) else { return }
        var list = handled
        // Moved to the back rather than skipped, so touching a file again keeps
        // it away from the cull.
        list.removeAll { $0 == mark }
        list.append(mark)
        handled = list
    }

    static func isHandled(_ url: URL) -> Bool {
        guard let mark = fingerprint(url) else { return false }
        return handled.contains(mark)
    }

    /// Is `url` sitting directly in `folder`, and not in a sub-tree of it?
    ///
    /// Both sides have their symbolic links resolved first. FSEvents hands back
    /// the real path, while the folder was stored as the user picked it, and
    /// `/tmp/…` against `/private/tmp/…` are the same folder spelled two ways.
    /// Comparing the spellings meant a folder reached through a link -- /tmp,
    /// an external disk, a Dropbox folder -- was watched and never fired once.
    static func isInside(_ url: URL, folder: URL) -> Bool {
        let parent = url.deletingLastPathComponent()
            .resolvingSymlinksInPath().standardizedFileURL.path
        let target = folder.resolvingSymlinksInPath().standardizedFileURL.path
        return parent == target
    }
}

/// Runs the watchers and does the conversions.
@MainActor
final class FolderService {

    private static let log = Logger(subsystem: "dev.local.myosotis", category: "watch")

    /// One file waiting its turn, with the folder and the recipe it came in
    /// under.
    ///
    /// The recipe travels with the file, and that is the fix for a real bug:
    /// the queue is shared by every watched folder, but `drain` used to be
    /// handed the petal of whichever folder had just fired. A file landing in
    /// B while A was still draining came out converted with A's recipe, into
    /// A/Converted -- the wrong conversion, in the wrong folder, under a name
    /// that gave no clue.
    private struct Job {
        let url: URL
        let folder: WatchedFolder
        let petal: Petal
    }

    private var watchers: [UUID: FolderWatcher] = [:]
    private let queue = DispatchQueue(label: "dev.local.myosotis.watch")
    /// One at a time. Converting four files at once on a laptop is slower than
    /// doing them in turn, and the progress card can only say one thing.
    private var working = false
    private var pending: [Job] = []

    var onReport: ((String) -> Void)?

    var runningCount: Int { watchers.count }

    // MARK: - Lifecycle

    func reload() {
        for watcher in watchers.values { watcher.stop() }
        watchers = [:]
        for folder in WatchedFolders.all where folder.exists {
            // A sequence recipe cannot watch a folder. A sequence is not one
            // file: every frame that lands re-triggers detection of the whole
            // shot, so dropping N frames in would start N encodes of the same
            // take, each one partial, each one writing its own output. There is
            // no moment at which the folder is known to be complete, so the
            // only honest answer is to refuse rather than to guess.
            if Recipes.named(folder.recipeID)?.mediaKind == .sequence {
                Self.log.notice("sequence recipe refused on \(folder.name, privacy: .public)")
                onReport?(L("%@: a sequence recipe cannot watch a folder", folder.name))
                continue
            }
            let watcher = FolderWatcher(folder: folder.url, queue: queue) { [weak self] urls in
                Task { @MainActor [weak self] in self?.noticed(urls, in: folder) }
            }
            if watcher.start() { watchers[folder.id] = watcher }
        }
        Self.log.notice("watchers=\(self.watchers.count, privacy: .public)")
    }

    func stop() {
        for watcher in watchers.values { watcher.stop() }
        watchers = [:]
    }

    // MARK: - Reacting

    private func noticed(_ urls: [URL], in folder: WatchedFolder) {
        guard let recipe = Recipes.named(folder.recipeID), let petal = recipe.petal else { return }
        let wantedKind = recipe.mediaKind

        for url in urls {
            // Our own output, and anything else under Converti/.
            guard !convertedFolderNames.contains(where: { url.path.contains("/\($0)/") })
            else { continue }
            // Directly inside the folder, not in some sub-tree of it.
            guard WatchedFolders.isInside(url, folder: folder.url) else { continue }
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            guard !isDirectory.boolValue else { continue }
            guard url.lastPathComponent.first != "." else { continue }
            // A frame of a sequence is never one file on its own -- see the
            // refusal in `reload`.
            guard MediaKind.of(url) != .sequence else { continue }
            // The recipe is for one kind of file. Everything else is left alone.
            guard wantedKind == nil || MediaKind.of(url) == wantedKind else { continue }
            guard !WatchedFolders.isHandled(url) else { continue }
            guard !pending.contains(where: { $0.url == url }) else { continue }
            pending.append(Job(url: url, folder: folder, petal: petal))
        }
        drain()
    }

    /// Takes the next job off the queue, whichever folder it belongs to, and
    /// runs it with *its own* recipe.
    private func drain() {
        guard !working, !pending.isEmpty else { return }
        working = true
        let job = pending.removeFirst()
        let url = job.url
        let folder = job.folder
        let petal = job.petal

        Task { @MainActor in
            defer {
                self.working = false
                self.drain()
            }
            guard await Self.settled(url) else {
                Self.log.notice("gave up, still being written: \(url.path, privacy: .public)")
                return
            }
            guard !WatchedFolders.isHandled(url) else { return }

            let destination = folder.url.appendingPathComponent(convertedFolderName)
            do {
                try FileManager.default.createDirectory(at: destination,
                                                        withIntermediateDirectories: true)
            } catch { return }

            self.onReport?(L("%@: %@ %@", folder.name, petal.label, url.lastPathComponent))

            // Marked before the conversion, not after: a petal that crashes or
            // fails must not be retried on every later event for ever.
            WatchedFolders.markHandled(url)

            let outcome = await Converter.$destinationOverride.withValue(destination) {
                await Converter.execute(petal, on: [url], report: { _ in })
            }
            Self.log.notice("\(folder.name, privacy: .public) \(outcome.message, privacy: .public)")
            self.onReport?(L("%@: %@", folder.name, outcome.message))
        }
    }

    /// Waits for the file to stop growing. A file still being copied in has a
    /// size that keeps changing, and converting it half-written produces
    /// garbage -- or a failure that then counts as handled.
    private static func settled(_ url: URL) async -> Bool {
        var previous = -1
        for _ in 0..<20 {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            else { return false }
            if size == previous, size > 0 { return true }
            previous = size
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return false
    }
}
