import Foundation

/// A petal, named and kept.
///
/// Stored the same way the last action is -- by its place in a ring, plus the
/// label the user saw -- for the same reason: a `PetalAction` is not Codable,
/// and the label is what lets a record that no longer matches be dropped
/// instead of firing the wrong petal. See `LastAction`.
struct Recipe: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var ring: String
    var kind: String
    var index: Int
    var option: Int?
    var label: String

    /// The kind of file this recipe knows how to deal with.
    var mediaKind: MediaKind? { MediaKind(rawValue: kind) }

    /// The petal to fire, or nil when the rings have moved under it.
    var petal: Petal? {
        guard let mediaKind, let ring = Ring.named(ring) else { return nil }
        let petals = ring.petals(for: mediaKind)
        guard index >= 0, index < petals.count else { return nil }
        let petal = petals[index]

        guard let option else {
            guard petal.label == label else { return nil }
            return Petal(label: name, sub: nil, action: petal.action)
        }
        guard option >= 0, option < petal.options.count else { return nil }
        let chosen = petal.options[option]
        guard "\(petal.label) \(chosen.label)" == label else { return nil }
        return Petal(label: name, sub: nil, action: chosen.action)
    }

    /// Reads as "JPG q 90 · image". No grammar: a label and a kind, separated.
    var summary: String {
        "\(label) · \(mediaKind?.label ?? kind)"
    }
}

enum Recipes {

    private static let key = "recipes"

    static var all: [Recipe] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let list = try? JSONDecoder().decode([Recipe].self, from: data) else {
                return []
            }
            return list
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func named(_ id: UUID) -> Recipe? {
        all.first { $0.id == id }
    }

    /// Turns whatever was done last into a keepable recipe. Returns nil when
    /// there is nothing to keep, or when the stored action no longer resolves.
    static func fromLastAction(named name: String) -> Recipe? {
        guard let record = LastActions.stored,
              let kind = MediaKind(rawValue: record.kind),
              LastActions.petal(for: kind) != nil else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Recipe(name: trimmed.isEmpty ? record.label : trimmed,
                      ring: record.ring,
                      kind: record.kind,
                      index: record.index,
                      option: record.option,
                      label: record.label)
    }

    static func add(_ recipe: Recipe) {
        var list = all
        list.append(recipe)
        all = list
    }

    static func remove(_ id: UUID) {
        all = all.filter { $0.id != id }
        // A folder pointing at a recipe that is gone would silently do nothing,
        // so it goes too.
        WatchedFolders.dropAll(using: id)
    }
}
