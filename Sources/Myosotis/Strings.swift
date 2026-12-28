import Foundation

/// Everything the user reads goes through `L`.
///
/// A Swift table rather than `.strings` files in `.lproj` folders, for one
/// concrete reason: `--selftest` runs the bare executable, which has no bundle
/// at all, so `Bundle.main.localizedString` would return the key every time and
/// the French side would never be tested. A table in the binary behaves the
/// same in the bundle and out of it, and the self-test can walk every key.
///
/// Keys are the English text. A missing key therefore degrades to English
/// rather than to a visible identifier -- and the self-test fails, so it does
/// not stay missing.
enum Lang: String, CaseIterable {
    case system, en, fr

    var label: String {
        switch self {
        case .system: return L("Follow the system")
        case .en:     return "English"
        case .fr:     return "Français"
        }
    }
}

enum Loc {

    private static let key = "language"

    /// What the user picked, which may be "follow the system".
    static var preference: Lang {
        get {
            guard let raw = UserDefaults.standard.string(forKey: key),
                  let lang = Lang(rawValue: raw) else { return .system }
            return lang
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            resolved = resolve(newValue)
        }
    }

    /// The language actually in use: never `.system`.
    static var resolved: Lang = resolve(preference)

    private static func resolve(_ preference: Lang) -> Lang {
        guard preference == .system else { return preference }
        // Only French gets a translation, so anything else is English.
        let codes = Locale.preferredLanguages.map { $0.lowercased() }
        return codes.first?.hasPrefix("fr") == true ? .fr : .en
    }

    static func t(_ key: String) -> String {
        guard resolved == .fr else { return key }
        return french[key] ?? key
    }

    /// Every key, for the self-test.
    static var keys: [String] { Array(french.keys) }

    /// Keys that no `L("…")` literal mentions, because they are resolved from a
    /// stored value: theme names go through `Theme.label`, and "Follow the
    /// system" through `Lang.label`. `tools/check-strings.sh` knows about these.
    static let indirectKeys = ["Night", "Stained glass", "Spectrum", "Follow the system"]

    static let french: [String: String] = [
        // MARK: Rings and kinds
        "Convert": "Convertir",
        "Tools": "Outils",
        "Actions": "Actions",
        "image": "image",
        "video": "vidéo",
        "audio": "audio",
        "sequence": "séquence",
        "document": "document",
        "archive": "archive",
        "file": "fichier",

        // MARK: Petal labels
        "Path": "Chemin",
        "File": "Fichier",
        "Move": "Déplacer",
        "Shelf": "Étagère",
        "Icon": "Icône",
        "Compress": "Compresser",
        "Lighten": "Alléger",
        "text kept": "texte gardé",
        "scans · 150 dpi": "scans · 150 dpi",
        "%@: no smaller than the original, nothing written": "%@ : pas plus léger que l'original, rien d'écrit",
        "%d no smaller, left alone": "%d pas plus léger, laissé tel quel",
        "Clean": "Nettoyer",
        "Still frame": "Image fixe",
        "Audio only": "Audio seul",
        "No audio": "Sans audio",
        "Text": "Texte",
        "Subtitles": "Sous-titres",
        "Gaps": "Trous",
        "Sheet": "Planche",
        "1st frame": "1re image",
        "1st page": "1re page",
        "Merge": "Fusionner",
        "Extract": "Extraire",
        "List": "Lister",
        "Fades": "Fondus",

        // MARK: Petal subtitles
        "copy": "copier",
        "to…": "vers…",
        "keep": "garder",
        "here": "ici",
        "reveal": "révéler",
        "send": "envoyer",
        "width": "largeur",
        "check": "vérifier",
        "contact": "contact",
        "per frame": "par image",
        "into one PDF": "en un PDF",
        "text layer": "couche texte",
        "plain text": "texte brut",
        "transcribe": "transcrire",
        "alongside": "à côté",
        "without opening": "sans ouvrir",
        "remux": "remux",
        "review": "review",
        "sharing": "partage",
        "light": "léger",
        "strong": "fort",
        "compact": "compact",

        // MARK: Units inside petal subtitles
        "0.3 s": "0,3 s",
        "1 s": "1 s",
        "2 s": "2 s",
        "24 fps": "24 i/s",
        "25 fps": "25 i/s",
        "30 fps": "30 i/s",
        "48 fps": "48 i/s",
        "8 MB": "8 Mo",
        "10 MB": "10 Mo",
        "< 25 MB": "< 25 Mo",
        "PCM 24-bit": "PCM 24 bits",

        // MARK: Themes
        "Night": "Nuit",
        "Stained glass": "Vitrail",
        "Spectrum": "Spectre",
        "Square corners": "Angles droits",
        "Rounded corners": "Angles arrondis",

        // MARK: Originals
        "Keep the original": "Garder l'original",
        "Move the original to the Trash": "Mettre l'original à la corbeille",
        "Ask on every conversion": "Demander à chaque conversion",
        "Keep": "Garder",
        "Move to the Trash": "Mettre à la corbeille",
        "Move the original to the Trash?": "Mettre l'original à la corbeille ?",
        "Move %d originals to the Trash?": "Mettre %d originaux à la corbeille ?",
        "%@ is written.\n\n%@%@": "%@ est écrit.\n\n%@%@",
        "\n… and %d more": "\n… et %d autres",
        "original moved to the Trash": "original à la corbeille",
        "%d originals moved to the Trash": "%d originaux à la corbeille",
        "original kept": "original non supprimé",
        "%d to the Trash, %d kept": "%d à la corbeille, %d non supprimés",
        "The Trash, never a permanent delete": "La corbeille, jamais une suppression définitive",

        // MARK: Menu
        "Myosotis — idle": "Myosotis — en veille",
        "Myosotis — allowed, but the tap is refused":
            "Myosotis — autorisé, mais le tap est refusé",
        "Myosotis — access refused": "Myosotis — accès refusé",
        "Drag a file + ⇧ convert · ⌃ tools · ⇧⌃ actions":
            "Glisse un fichier + ⇧ convertir · ⌃ outils · ⇧⌃ actions",
        "In the wheel: arrows move · Space settings · ⏎ run · ⎋ cancel":
            "Dans la roue : les flèches déplacent · Espace réglages · ⏎ lancer · ⎋ annuler",
        "ffmpeg: ready": "ffmpeg : prêt",
        "ffmpeg: missing — click to install": "ffmpeg : absent — cliquer pour l'installer",
        "ffmpeg is not installed": "ffmpeg n'est pas installé",
        "Without it: no WEBP, no VP9, no AV1, no Opus, no fades, no denoise. macOS reads WebP but cannot write it, so this is not a system codec you can turn on — ffmpeg is the only way.\n\nOne command installs it:\n\n    %@\n\nThen quit and reopen Myosotis: this line will read « ffmpeg: ready ».":
            "Sans lui : pas de WEBP, pas de VP9, pas d'AV1, pas d'Opus, pas de fondus, pas de denoise. macOS lit le WebP mais ne sait pas l'écrire, donc ce n'est pas un codec système à activer — ffmpeg est la seule voie.\n\nUne commande l'installe :\n\n    %@\n\nPuis quitte et rouvre Myosotis : cette ligne dira « ffmpeg : prêt ».",
        "Copy and open Terminal": "Copier et ouvrir le Terminal",
        "Copy the command": "Copier la commande",
        "Command copied": "Commande copiée",
        "Command copied — paste it in the Terminal": "Commande copiée — colle-la dans le Terminal",
        "Appearance": "Apparence",
        "Originals": "Originaux",
        "Language": "Langue",
        "Follow the system": "Suivre le système",
        "Accessibility settings…": "Réglages d'accessibilité…",
        "Quit Myosotis": "Quitter Myosotis",

        // La fenêtre « Comment ça marche »
        "How it works…": "Comment ça marche…",
        "Dragging out moves the file": "Sortir un fichier le déplace",
        "Send with AirDrop": "Envoyer par AirDrop",
        "How Myosotis works": "Comment marche Myosotis",
        "Myosotis converts a file where it already is. You never open it: you drag a file, hold a key, and a wheel opens under the mouse.":
            "Myosotis convertit un fichier là où il est déjà. On ne l'ouvre jamais : on glisse un fichier, on tient une touche, et une roue s'ouvre sous la souris.",
        "The gesture": "Le geste",
        "1. Start dragging a file, from the Finder or from anywhere else.":
            "1. Commence à glisser un fichier, depuis le Finder ou d'ailleurs.",
        "2. While still dragging, hold a key. The wheel opens.":
            "2. Sans lâcher, tiens une touche. La roue s'ouvre.",
        "3. Let go over a petal. That is the conversion.":
            "3. Relâche sur un pétale. C'est la conversion.",
        "Let go of the key instead and the wheel closes, handing the drag back to the Finder.":
            "Si tu lâches la touche à la place, la roue se ferme et rend le glisser au Finder.",
        "Three keys, three wheels": "Trois touches, trois roues",
        "⇧ Shift — convert: the formats this kind of file can become.":
            "⇧ Majuscule — convertir : les formats que ce type de fichier peut devenir.",
        "⌃ Control — tools: compress, resize, extract, transcribe, read aloud.":
            "⌃ Contrôle — outils : compresser, redimensionner, extraire, transcrire, lire à voix haute.",
        "⇧⌃ — actions: copy, move, reveal, park on the shelf.":
            "⇧⌃ — actions : copier, déplacer, révéler, poser sur l'étagère.",
        "⌘ and ⌥ are left alone, because the Finder already uses them during a drag.":
            "⌘ et ⌥ sont laissées tranquilles : le Finder s'en sert déjà pendant un glisser.",
        "Without the mouse": "Sans la souris",
        "Arrows move through the wheel as if it were a map — the petal you reach is the one in that direction, not the next one in a list.":
            "Les flèches parcourent la roue comme une carte — le pétale atteint est celui qui se trouve dans cette direction, pas le suivant dans une liste.",
        "Space opens a petal's settings · ⏎ runs · ⎋ cancels.":
            "Espace ouvre les réglages d'un pétale · ⏎ lance · ⎋ annule.",
        "What happens to your file": "Ce qui arrive à ton fichier",
        "The converted file is written next to the original, which is left alone.":
            "Le fichier converti est écrit à côté de l'original, qui n'est pas touché.",
        "The menu can change that: the original can go to the Trash instead, or be asked about each time. It is never deleted outright.":
            "Le menu peut changer ça : l'original peut aller à la corbeille, ou être demandé à chaque fois. Il n'est jamais supprimé sec.",
        "The size of the result is shown on each petal before you let go.":
            "La taille du résultat est annoncée sur chaque pétale avant que tu relâches.",
        "The shelf": "L'étagère",
        "A place to put files down mid-drag, to pick them all up later. Drop them on the Shelf petal, then drag them out together.":
            "Un endroit où poser des fichiers en cours de route, pour les reprendre ensemble plus tard. Relâche-les sur le pétale Étagère, puis sors-les d'un bloc.",
        "Dragging out of the shelf moves the file by default. The menu can make it copy instead.":
            "Sortir un fichier de l'étagère le déplace, par défaut. Le menu peut le faire copier à la place.",
        "A tab on the edge of the screen shows how many files are on it. Rest the mouse on it to slide the shelf out, or drop a file on it.":
            "Une languette au bord de l'écran dit combien de fichiers elle porte. Pose la souris dessus pour faire sortir l'étagère, ou lâche un fichier dessus.",
        "Shake a file while dragging it: a bubble comes up under the cursor to shelve it.":
            "Secoue un fichier pendant que tu le glisses : une bulle vient sous le curseur pour le ranger.",
        "A folder can be given a recipe. Anything dropped in it is converted on its own, into a « Converted » subfolder.":
            "On peut donner une recette à un dossier. Tout ce qu'on y dépose est converti tout seul, dans un sous-dossier « Converti ».",
        "Video, audio and WEBP need ffmpeg, which is not bundled. The menu line says whether it is there, and offers the one command that installs it.":
            "La vidéo, l'audio et le WEBP demandent ffmpeg, qui n'est pas embarqué. La ligne du menu dit s'il est là, et propose la commande qui l'installe.",
        "Why it asks for Accessibility": "Pourquoi elle demande l'Accessibilité",
        "macOS gives an app no way to know that a drag is happening. Myosotis listens for the mouse and the modifier keys, and that listening is what needs the permission. It never types for you and never reads what you type.":
            "macOS ne donne à une app aucun moyen de savoir qu'un glisser est en cours. Myosotis écoute la souris et les touches de modification, et c'est cette écoute qui demande l'autorisation. Elle ne tape jamais à ta place et ne lit jamais ce que tu tapes.",

        // MARK: Updates
        "Check for updates…": "Chercher une mise à jour…",
        "Update available — %@": "Mise à jour disponible — %@",
        "Install version %@?": "Installer la version %@ ?",
        "Myosotis will download it, replace itself and reopen. It takes a few seconds.":
            "Myosotis va la télécharger, se remplacer et rouvrir. Ça prend quelques secondes.",
        "Install": "Installer",
        "Later": "Plus tard",
        "Myosotis is up to date": "Myosotis est à jour",
        "Could not reach GitHub": "GitHub est injoignable",
        "The update was not installed": "La mise à jour n'a pas été installée",
        "The build downloaded is not signed by this project's certificate, so it was thrown away. Nothing on your Mac was changed.":
            "La version téléchargée n'est pas signée par le certificat de ce projet, elle a été jetée. Rien n'a été changé sur ton Mac.",
        "The download did not finish. Nothing on your Mac was changed.":
            "Le téléchargement ne s'est pas terminé. Rien n'a été changé sur ton Mac.",
        "%@\n\nNothing on your Mac was changed.": "%@\n\nRien n'a été changé sur ton Mac.",
        "Updating Myosotis": "Mise à jour de Myosotis",
        "Version %@": "Version %@",
        "Downloading…": "Téléchargement…",
        "Update complete — restarting": "Mise à jour terminée — redémarrage",
        "OK": "OK",
        "Myosotis needs Accessibility access": "Myosotis a besoin de l'accès Accessibilité",
        "Myosotis is ready": "Myosotis est prêt",

        // MARK: Shelf
        "Shelf — %d file(s)": "Étagère — %d fichier(s)",
        "Empty.\n\nDrag files here, or use\nthe « Shelf » petal (⇧⌃).":
            "Vide.\n\nGlisse des fichiers ici, ou utilise\nla pétale « Étagère » (⇧⌃).",
        "Open the shelf on drop": "Ouvrir l'étagère au dépôt",
        "Open at login": "Ouvrir au démarrage",
        "macOS is waiting for your approval": "macOS attend ton autorisation",
        "Tick Myosotis in the list macOS just opened": "Coche Myosotis dans la liste que macOS vient d'ouvrir",
        "Move Myosotis to Applications, or it won't be found at login": "Mets Myosotis dans Applications, sinon elle ne sera pas trouvée au démarrage",
        "Empty the shelf": "Vider l'étagère",
        "Clear": "Vider",
        "Edge tab": "Languette au bord de l'écran",
        "Left edge": "À gauche",
        "Right edge": "À droite",
        "Hidden": "Masquée",
        "Shake a dragged file to shelve it": "Secouer un fichier pour le ranger",
        "Shelve": "Ranger",
        "Already there": "Déjà là",
        "%d on the shelf": "%d sur l'étagère",
        "Drag all": "Tout glisser",
        "Drag every file out at once": "Sortir tous les fichiers d'un seul geste",
        "Shelved": "Rangé",
        "Remove from the shelf": "Retirer de l'étagère",
        "On the shelf · %d file(s)": "Sur l'étagère · %d fichier(s)",
        "Already on the shelf · %d in all": "Déjà sur l'étagère · %d en tout",

        // MARK: Recipes and watched folders
        "Recipes": "Recettes",
        "Watched folders": "Dossiers surveillés",
        "Save the last action…": "Enregistrer la dernière action…",
        "No recipe": "Aucune recette",
        "Clicking a recipe deletes it": "Cliquer une recette la supprime",
        "Delete this recipe": "Supprimer cette recette",
        "Save a recipe": "Enregistrer une recette",
        "The last action: %@.": "La dernière action : %@.",
        "Save": "Enregistrer",
        "Cancel": "Annuler",
        "This action can no longer be saved": "Cette action ne peut plus être enregistrée",
        "Recipe « %@ » saved": "Recette « %@ » enregistrée",
        "Recipe « %@ » deleted": "Recette « %@ » supprimée",
        "%@ — out of date": "%@ — périmée",
        "A recipe is needed first": "Il faut d'abord une recette",
        "Watch a folder…": "Surveiller un dossier…",
        "with « %@ »": "avec « %@ »",
        "Watch": "Surveiller",
        "Everything arriving in this folder will get « %@ ».":
            "Tout ce qui arrive dans ce dossier recevra « %@ ».",
        "%@ watched · %@": "%@ surveillé · %@",
        "%@ is no longer watched": "%@ n'est plus surveillé",
        "Stop watching": "Ne plus surveiller",
        "%@ — not found": "%@ — introuvable",
        "recipe gone": "recette disparue",
        "Results go to %@/ · click to stop":
            "Les résultats vont dans %@/ · cliquer pour arrêter",
        "Converted": "Converti",
        "%@: %@": "%@ : %@",
        "%@: %@ %@": "%@ : %@ %@",
        "folder": "dossier",

        // MARK: Conversion messages
        "Path copied": "Chemin copié",
        "File copied": "Fichier copié",
        "Revealed in the Finder": "Révélé dans le Finder",
        "%@ failed": "%@ : échec",
        "%@ failed (%d/%d)": "%@ : échec (%d/%d)",
        "%@ → %d files": "%@ → %d fichiers",
        "%d files": "%d fichiers",
        "%d of %d files": "%d fichiers sur %d",
        "%d left aside": "%d laissé(s) de côté",
        "%@ → %@ · %d images": "%@ → %@ · %d images",
        "ZIP → %@": "ZIP → %@",
        "%@ → %d images": "%@ → %d images",

        "%@ → %d ok, %d failed": "%@ → %d ok, %d échec",
        "ZIP failed": "ZIP a échoué",
        "No sequence recognised here": "Aucune séquence reconnue ici",
        "DPX: ImageIO cannot read it, ffmpeg is needed":
            "DPX : illisible par ImageIO, il faut ffmpeg",
        "ffmpeg missing — brew install ffmpeg": "ffmpeg absent — brew install ffmpeg",
        "%@ is not supported for writing here":
            "%@ : écriture non prise en charge ici",
        "No text layer: this PDF is an image": "Aucune couche texte : ce PDF est une image",
        "Merge: at least two PDFs are needed": "Fusionner : il faut au moins deux PDF",
        "Merge → %@ · %d pages": "Fusion → %@ · %d pages",
        "Merge failed": "Fusion : échec",
        "PDF failed": "PDF : échec",
        "PDF %@ → %@ · %d page(s)": "PDF %@ → %@ · %d page(s)",
        "Sheet failed": "Planche : échec",
        "Sheet → %@": "Planche → %@",
        "GIF failed": "GIF : échec",
        "GIF → %@": "GIF → %@",
        "GIF → %@ · %d images": "GIF → %@ · %d images",
        "GIF %d/%d": "GIF %d/%d",
        "GIF %d images": "GIF %d images",
        "Extracted → %@ · %d file(s)": "Extrait → %@ · %d fichier(s)",
        "Extract failed (%d/%d)": "Extraire : échec (%d/%d)",
        "web page": "page web",
        "vector drawing": "dessin vectoriel",
        "still vector": "toujours vectoriel",
        "Icon size": "Taille d'icône",
        "Native size": "Taille d'origine",
        "US Letter": "Lettre US",
        "Letter": "Lettre",
        "Image": "Image",
        "US size": "format US",
        "half A4": "demi-A4",
        "no margin": "telle quelle",
        "A5 (half A4)": "A5 (demi-A4)",
        "Full page": "Page entière",
        "full page": "page entière",
        "Desktop": "Bureau",
        "Tablet": "Tablette",
        "Mobile": "Téléphone",
        "Read the text": "Lire le texte",
        "Extract: this archive unpacks to far more than its own size":
            "Extraire : cette archive se déplie bien au-delà de sa propre taille",
        "%@: a sequence recipe cannot watch a folder":
            "%@ : une recette « séquence » ne peut pas surveiller un dossier",
        "List: unreadable archive": "Lister : archive illisible",
        "%d file(s) · %@… · list copied": "%d fichier(s) · %@… · liste copiée",
        "%d images, %@, no gap": "%d images, %@, aucun trou",
        "%d gap(s): %@%@": "%d trou(s) : %@%@",
        "%@ contact sheet": "%@ planche",

        // MARK: File actions
        "AirDrop: unavailable": "AirDrop : indisponible",
        "AirDrop: these files cannot be sent":
            "AirDrop : ces fichiers ne peuvent pas être envoyés",
        "AirDrop opened": "AirDrop ouvert",
        "AirDrop opened · %d files": "AirDrop ouvert · %d fichiers",
        "Move here": "Déplacer ici",
        "Move « %@ » to…": "Déplacer « %@ » vers…",
        "Move %d files to…": "Déplacer %d fichiers vers…",
        "Move cancelled": "Déplacement annulé",
        "Moved → %@/%@": "Déplacé → %@/%@",
        "Moved → %@ · %d files": "Déplacé → %@ · %d fichiers",
        "Move failed (%d/%d)": "Déplacement : échec (%d/%d)",
        "Moved %d, failed %d": "Déplacé %d, échoué %d",
        "Terminal: not found": "Terminal : introuvable",
        "Terminal failed": "Terminal : échec",
        "Terminal → %@": "Terminal → %@",

        // MARK: Transcription
        "Transcription: speech recognition access refused":
            "Transcription : accès à la reconnaissance vocale refusé",
        "Transcription: « %@ » is not installed for offline use":
            "Transcription : « %@ » n'est pas installé pour le hors-ligne",
        "Transcription: no speech recognised": "Transcription : aucune parole reconnue",
        "Transcription failed": "Transcription : échec",
        // Lecture à voix haute
        "Read aloud": "Lire à voix haute",
        "Read aloud: no text in this file": "Lecture : aucun texte dans ce fichier",
        "Read aloud: no « %@ » voice installed": "Lecture : aucune voix « %@ » installée",
        "Read aloud failed": "Lecture : échec",
        "Reading aloud… %d %%": "Lecture à voix haute… %d %%",
        "basic voice": "voix basique",
        // Données
        "data": "données",
        "Data: the file could not be read": "Données : fichier illisible",
        "JSON: invalid file (%@)": "JSON : fichier invalide (%@)",
        "JSON: not a list of rows, no table to make": "JSON : pas une liste de lignes, aucun tableau possible",
        "Data: the file is empty": "Données : le fichier est vide",
        "line %d, column %d": "ligne %d, colonne %d",
        "indented": "indenté",
        "one line": "une ligne",
        "commas": "virgules",
        "semicolons": "points-virgules",
        "tabs": "tabulations",
        "Data URI: file too large (over 10 MB)": "Data URI : fichier trop gros (plus de 10 Mo)",
        "Data URI copied · %@": "Data URI copiée · %@",
        "heavy to inline": "lourde à intégrer",
        "Transcribing…": "Transcription…",
        "Extracting the audio…": "Extraction de l'audio…",

        // MARK: Misc
        "%@ %d %%": "%@ %d %%",
    ]
}

/// The one function the rest of the app calls.
func L(_ key: String) -> String { Loc.t(key) }

/// Same, with arguments. The French translation must carry the same
/// placeholders in the same order, which the self-test checks.
func L(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: Loc.t(key), arguments: arguments)
}
