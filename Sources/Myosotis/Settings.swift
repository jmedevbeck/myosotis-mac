import AppKit

/// What happens to the file that was dragged, once its conversion has succeeded.
enum OriginalPolicy: String, CaseIterable {
    /// Leave it exactly where it is. The default, and what Myosotis did before.
    case keep
    /// Move it to the Trash. Never an unlink: a wrong call has to be undoable.
    case trash
    /// Ask, once per conversion, listing the files.
    case ask

    var label: String {
        switch self {
        case .keep:  return L("Keep the original")
        case .trash: return L("Move the original to the Trash")
        case .ask:   return L("Ask on every conversion")
        }
    }
}

enum Settings {
    private static let originalsKey = "originals"

    /// Set by `--selftest`, so a policy the user picked can never reach the
    /// fixtures through their own preferences file.
    static var isSelfTest = false

    static var originals: OriginalPolicy {
        get {
            guard !isSelfTest else { return .keep }
            return OriginalPolicy(rawValue:
                UserDefaults.standard.string(forKey: originalsKey) ?? "") ?? .keep
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: originalsKey) }
    }
}

/// Moving the source out of the way after a conversion.
enum Originals {

    /// Applies the user's policy to `urls`, and returns what to append to the
    /// result message. Only ever called after a conversion that fully succeeded.
    @MainActor
    static func dispose(_ urls: [URL], producing output: String) async -> String? {
        switch Settings.originals {
        case .keep:
            return nil
        case .trash:
            return trash(urls)
        case .ask:
            guard confirm(urls, producing: output) else { return nil }
            return trash(urls)
        }
    }

    @MainActor
    private static func confirm(_ urls: [URL], producing output: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = urls.count == 1
            ? L("Move the original to the Trash?")
            : L("Move %d originals to the Trash?", urls.count)
        let names = urls.prefix(8).map(\.lastPathComponent).joined(separator: "\n")
        let more = urls.count > 8 ? L("\n… and %d more", urls.count - 8) : ""
        alert.informativeText = L("%@ is written.\n\n%@%@", output, names, more)
        // The safe button first, so Return keeps the file.
        alert.addButton(withTitle: L("Keep"))
        alert.addButton(withTitle: L("Move to the Trash"))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// The Trash, never `removeItem`: the Finder can put it back.
    static func trash(_ urls: [URL]) -> String? {
        var moved = 0
        var failed = 0
        for url in urls {
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                moved += 1
            } catch {
                failed += 1
            }
        }
        if moved == 0 { return failed > 0 ? L("original kept") : nil }
        if failed > 0 { return L("%d to the Trash, %d kept", moved, failed) }
        return moved == 1 ? L("original moved to the Trash")
                          : L("%d originals moved to the Trash", moved)
    }
}

// MARK: - Repeating the last action

/// What the user last fired, stored by position rather than by value.
///
/// A `PetalAction` is not Codable and making it so would mean versioning every
/// case. Storing where the petal sat instead keeps the file tiny -- and the
/// label is kept alongside so a stale record can be spotted: if the rings have
/// changed shape since, the label no longer matches and the record is dropped
/// rather than firing the wrong petal.
struct LastAction: Codable, Equatable {
    var ring: String
    var kind: String
    var index: Int
    /// nil means the petal's own default, not one of its settings.
    var option: Int?
    var label: String
}

enum LastActions {

    private static let key = "lastAction"

    static var stored: LastAction? {
        get {
            guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(LastAction.self, from: data)
        }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                UserDefaults.standard.removeObject(forKey: key)
                return
            }
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func record(ring: Ring, kind: MediaKind, index: Int, option: Int?, label: String) {
        // The self-test fires hundreds of petals; it must not leave one behind
        // as the user's last action.
        guard !Settings.isSelfTest else { return }
        stored = LastAction(ring: ring.id, kind: kind.rawValue,
                            index: index, option: option, label: label)
    }

    /// The petal to fire again, or nil when there is nothing to repeat for this
    /// kind of file. A JPG petal makes no sense on a video, so a record for
    /// another kind simply does not offer itself.
    static func petal(for kind: MediaKind) -> Petal? {
        guard let record = stored,
              record.kind == kind.rawValue,
              let ring = Ring.named(record.ring) else { return nil }
        let petals = ring.petals(for: kind)
        guard record.index >= 0, record.index < petals.count else { return nil }
        let petal = petals[record.index]
        guard petal.enabled else { return nil }

        guard let slot = record.option else {
            guard petal.label == record.label else { return nil }
            return petal
        }
        guard slot >= 0, slot < petal.options.count else { return nil }
        let option = petal.options[slot]
        let label = "\(petal.label) \(option.label)"
        guard label == record.label else { return nil }
        return Petal(label: label, sub: nil, action: option.action)
    }

    static func label(for kind: MediaKind) -> String? {
        petal(for: kind)?.label
    }
}
