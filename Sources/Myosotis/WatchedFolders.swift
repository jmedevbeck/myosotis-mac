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

    static var handled: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: doneKey) ?? []) }
        set {
            // Unbounded growth would mean a preferences file that only ever
            // gets bigger. The oldest entries go once it is large.
            var list = Array(newValue)
            if list.count > 2000 { list = Array(list.suffix(2000)) }
            UserDefaults.standard.set(list, forKey: doneKey)
        }
    }

    static func markHandled(_ url: URL) {
        guard let mark = fingerprint(url) else { return }
        var set = handled
        set.insert(mark)
        handled = set
    }

    static func isHandled(_ url: URL) -> Bool {
        guard let mark = fingerprint(url) else { return false }
        return handled.contains(mark)
    }
}

/// Runs the watchers and does the conversions.
@MainActor
final class FolderService {

    private static let log = Logger(subsystem: "dev.local.myosotis", category: "watch")

    private var watchers: [UUID: FolderWatcher] = [:]
    private let queue = DispatchQueue(label: "dev.local.myosotis.watch")
    /// One at a time. Converting four files at once on a laptop is slower than
    /// doing them in turn, and the progress card can only say one thing.
    private var working = false
    private var pending: [URL] = []

    var onReport: ((String) -> Void)?

    var runningCount: Int { watchers.count }

    // MARK: - Lifecycle

    func reload() {
        for watcher in watchers.values { watcher.stop() }
        watchers = [:]
        for folder in WatchedFolders.all where folder.exists {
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
            guard url.deletingLastPathComponent().standardizedFileURL
                    == folder.url.standardizedFileURL else { continue }
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            guard !isDirectory.boolValue else { continue }
            guard url.lastPathComponent.first != "." else { continue }
            // The recipe is for one kind of file. Everything else is left alone.
            guard wantedKind == nil || MediaKind.of(url) == wantedKind else { continue }
            guard !WatchedFolders.isHandled(url) else { continue }
            guard !pending.contains(url) else { continue }
            pending.append(url)
        }
        drain(petal: petal, in: folder)
    }

    private func drain(petal: Petal, in folder: WatchedFolder) {
        guard !working, !pending.isEmpty else { return }
        working = true
        let url = pending.removeFirst()

        Task { @MainActor in
            defer {
                self.working = false
                self.drain(petal: petal, in: folder)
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
