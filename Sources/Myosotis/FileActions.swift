import AppKit

/// The actions that hand a file to something else instead of converting it.
///
/// All three need the app in front: a share sheet, an open panel and a
/// launched Terminal all want a foreground app, and Myosotis normally has no
/// window at all -- the wheel is a non-activating panel on purpose.
@MainActor
enum FileActions {

    // MARK: - AirDrop

    private static var airDropService: NSSharingService? {
        NSSharingService(named: .sendViaAirDrop)
    }

    /// Asked while the petal list is built, which happens off the main actor,
    /// so it must not touch anything main-actor-isolated. Both checks below are
    /// plain lookups, not UI.
    nonisolated static var canAirDrop: Bool {
        NSSharingService(named: .sendViaAirDrop) != nil
    }

    static func airDrop(_ urls: [URL]) -> String {
        guard let service = airDropService else { return L("AirDrop: unavailable") }
        guard service.canPerform(withItems: urls) else {
            return L("AirDrop: these files cannot be sent")
        }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
        // The sheet is the user's from here on: whether anything is actually
        // sent is between them and the other machine, so claiming a send would
        // be a lie.
        return urls.count == 1 ? L("AirDrop opened")
                               : L("AirDrop opened · %d files", urls.count)
    }

    // MARK: - Move

    /// Asks where, then moves. Across volumes `moveItem` copies and unlinks by
    /// itself, so one call covers both cases.
    static func move(_ urls: [URL]) -> (moved: Int, failed: Int, message: String) {
        guard let first = urls.first else { return (0, 0, "") }

        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L("Move here")
        panel.message = urls.count == 1
            ? L("Move « %@ » to…", first.lastPathComponent)
            : L("Move %d files to…", urls.count)
        panel.directoryURL = first.deletingLastPathComponent()

        guard panel.runModal() == .OK, let folder = panel.url else {
            return (0, 0, L("Move cancelled"))
        }

        var moved = 0
        var failed = 0
        var last: String?
        for url in urls {
            let target = Converter.output(in: folder,
                                          base: url.deletingPathExtension().lastPathComponent,
                                          ext: url.pathExtension)
            // Same folder, nothing to do -- and `output` would have invented a
            // "(1)" name, which would look like a duplicate.
            if url.deletingLastPathComponent().standardizedFileURL
                == folder.standardizedFileURL {
                moved += 1
                last = url.lastPathComponent
                continue
            }
            do {
                try FileManager.default.moveItem(at: url, to: target)
                moved += 1
                last = target.lastPathComponent
            } catch {
                failed += 1
            }
        }

        if failed == 0, moved == 1, let last {
            return (moved, failed, L("Moved → %@/%@", folder.lastPathComponent, last))
        }
        if failed == 0 {
            return (moved, failed, L("Moved → %@ · %d files", folder.lastPathComponent, moved))
        }
        if moved == 0 {
            return (moved, failed, L("Move failed (%d/%d)", failed, urls.count))
        }
        return (moved, failed, L("Moved %d, failed %d", moved, failed))
    }

    // MARK: - Terminal

    private static var terminalURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
    }

    nonisolated static var canOpenTerminal: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") != nil
    }

    /// Opens Terminal.app on the containing folder. Terminal, not iTerm or
    /// another one: there is no system-wide "default terminal" to ask.
    static func openTerminal(_ urls: [URL]) async -> String {
        guard let terminal = terminalURL else { return L("Terminal: not found") }
        guard let first = urls.first else { return "" }
        let isDirectory = (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory)
            == true
        let folder = isDirectory ? first : first.deletingLastPathComponent()

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            try await NSWorkspace.shared.open([folder], withApplicationAt: terminal,
                                              configuration: configuration)
            return L("Terminal → %@", folder.lastPathComponent)
        } catch {
            return L("Terminal failed")
        }
    }
}
