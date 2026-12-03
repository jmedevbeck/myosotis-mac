import Foundation
import CoreServices

/// One FSEvents stream per watched folder.
///
/// FSEvents rather than a timer: it is what the system already runs for
/// Spotlight, it survives sleep, and it reports the paths that changed instead
/// of making us walk the folder. `kFSEventStreamCreateFlagFileEvents` is what
/// turns "something under this folder changed" into "this file changed".
final class FolderWatcher {

    /// Called with the paths that changed, on the queue given at init.
    private let onChange: ([URL]) -> Void
    private let folder: URL
    private let queue: DispatchQueue
    private var stream: FSEventStreamRef?

    /// FSEvents coalesces within this window, so a file written in several
    /// chunks arrives as one event rather than a dozen.
    private static let latency: CFTimeInterval = 1.0

    init(folder: URL, queue: DispatchQueue, onChange: @escaping ([URL]) -> Void) {
        self.folder = folder
        self.queue = queue
        self.onChange = onChange
    }

    deinit { stop() }

    @discardableResult
    func start() -> Bool {
        guard stream == nil else { return true }

        let info = Unmanaged.passUnretained(self).toOpaque()
        var context = FSEventStreamContext(version: 0, info: info,
                                           retain: nil, release: nil,
                                           copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents
                            | kFSEventStreamCreateFlagNoDefer
                            | kFSEventStreamCreateFlagUseCFTypes)

        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            folderWatcherCallback,
            &context,
            [folder.path] as CFArray,
            // Only what happens from now on. Replaying the folder's whole
            // history on every launch would reconvert everything.
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            Self.latency,
            flags
        ) else { return false }

        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }
        stream = created
        return true
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    var isRunning: Bool { stream != nil }

    fileprivate func deliver(_ paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        onChange(urls)
    }
}

/// Top-level so it converts to a C function pointer.
private func folderWatcherCallback(stream: ConstFSEventStreamRef,
                                   info: UnsafeMutableRawPointer?,
                                   count: Int,
                                   paths: UnsafeMutableRawPointer,
                                   flags: UnsafePointer<FSEventStreamEventFlags>,
                                   ids: UnsafePointer<FSEventStreamEventId>) {
    guard let info, count > 0 else { return }
    let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
    // kFSEventStreamCreateFlagUseCFTypes makes this a CFArray of CFStrings
    // rather than a C array of C strings.
    guard let list = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
    watcher.deliver(list)
}
