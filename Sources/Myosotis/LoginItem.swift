import AppKit
import ServiceManagement

/// « Ouvrir au démarrage » : une ligne d'API, et trois complications qu'il
/// faut dire honnêtement.
///
/// C'est le réglage qui manquait le plus. Un outil de barre de menus, on ne
/// devrait jamais avoir à le lancer : il est là au réveil du Mac, ou il n'est
/// pas là. Et comme il n'a ni icône dans le Dock ni place dans ⌘Tab, quand il
/// est fermé on ne sait même pas par où le reprendre.
@MainActor
enum LoginItem {

    /// Ce que macOS répond, demandé à chaque fois -- jamais une copie dans
    /// `UserDefaults`.
    ///
    /// Une case qui se souvient de sa propre réponse mentirait la première
    /// fois que quelqu'un décoche Myosotis dans Réglages Système > Général >
    /// Ouverture, ce qu'il peut faire sans que l'app tourne. Le système
    /// détient la vérité ; nous ne faisons que l'afficher.
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static var isOn: Bool { status == .enabled }

    /// macOS a bien enregistré l'app et attend que l'utilisateur l'autorise.
    ///
    /// Ce n'est pas une erreur, et ce n'est pas « éteint » : c'est un
    /// troisième état, et le menu doit savoir le dire. Une case qui
    /// retomberait à « décoché » après un clic réussi ferait croire à un bug
    /// qui n'existe pas.
    static var waitsForApproval: Bool { status == .requiresApproval }

    /// Allume ou éteint. Renvoie une phrase à montrer, ou `nil` quand il n'y a
    /// rien à dire.
    static func set(_ on: Bool) -> String? {
        // L'autotest ne pose pas d'élément d'ouverture sur la machine de
        // celui qui le lance. Comme `seenIntro` et `originals`.
        guard !Settings.isSelfTest else { return nil }
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            return error.localizedDescription
        }
        guard on else { return nil }
        if waitsForApproval { return L("macOS is waiting for your approval") }
        if !isInstalled(Bundle.main.bundleURL) {
            return L("Move Myosotis to Applications, or it won't be found at login")
        }
        return nil
    }

    /// Ouvre le panneau où macOS garde la liste, pour le cas où il attend une
    /// autorisation : c'est là, et nulle part ailleurs, qu'on peut la donner.
    static func openSystemSettings() {
        let pane = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        guard let url = URL(string: pane) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Si le bundle est là où un élément d'ouverture peut compter le trouver.
    ///
    /// `SMAppService` retient l'app **par son chemin**. Myosotis construite
    /// dans `dist/` sur un volume externe s'enregistre très bien, puis ne
    /// s'ouvre pas au démarrage : à cet instant le volume n'est pas encore
    /// monté, ou pas monté du tout. C'est le genre de panne qui ne dit rien,
    /// donc on la prévient à l'avance. Pure, pour que l'autotest la vérifie
    /// sans rien enregistrer.
    nonisolated static func isInstalled(_ bundle: URL) -> Bool {
        let path = bundle.resolvingSymlinksInPath().standardizedFileURL.path
        if path.hasPrefix("/Applications/") { return true }
        let mine = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications")
            .resolvingSymlinksInPath().standardizedFileURL.path
        return path.hasPrefix(mine + "/")
    }
}
