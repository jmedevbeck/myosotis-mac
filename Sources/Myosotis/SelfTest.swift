import AVFoundation
import AppKit
import Speech
import CryptoKit
import ImageIO
import PDFKit

/// `Myosotis --selftest [dossier]` builds its own fixtures and fires every petal —
/// and every petal option — at them, then checks the wheel's geometry.
/// Nothing here runs in the normal app.
enum SelfTest {

    private static var failures = 0
    private static var passes = 0
    private static var skips = 0

    /// Any input file a petal left different from how it found it. Must stay
    /// empty: Myosotis writes beside the source and never touches it.
    private static var touchedSources: [String] = []

    /// `--part N` runs one share of the test, so the shares can run side by
    /// side: the whole of it is six minutes of mostly waiting. nil runs it all.
    /// Part 5 reads the clipboard and switches language, which the others would
    /// disturb: run it on its own, after them.
    static let parts = 5
    private static var part: Int?
    private static func wants(_ number: Int) -> Bool { part == nil || part == number }

    /// Which share fires the petals of a kind, split by measured time.
    private static func share(of kind: MediaKind) -> Int {
        switch kind {
        case .pdf, .archive: return 1
        case .video, .sequence: return 2
        default: return 3
        }
    }

    static func run(in directory: URL, part: Int? = nil) async -> Int32 {
        self.part = part
        // The test runs under the same bundle id as the app, so it would read
        // the user's own preferences. Pin the one that could delete fixtures.
        Settings.isSelfTest = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        say("Dossier de test : \(directory.path)")

        guard let image = makeImage(in: directory) else {
            say("FIXTURE image : ÉCHEC"); return 1
        }
        guard let tone = makeTone(in: directory) else {
            say("FIXTURE audio : ÉCHEC"); return 1
        }
        guard let silent = await makeSilentVideo(in: directory),
              let clip = await mux(video: silent, audio: tone, in: directory) else {
            say("FIXTURE vidéo : ÉCHEC"); return 1
        }
        guard let frame = makeSequence(in: directory) else {
            say("FIXTURE séquence : ÉCHEC (écriture EXR)"); return 1
        }
        // Documents: one per format AppKit can write, so Word -> PDF is tested
        // against a real .docx rather than against a text file renamed.
        var documents: [URL] = []
        for format in [TextOut.txt, .rtf, .docx] where format == .txt
            || PDFJobs.canWrite(format) {
            if let url = await MainActor.run(body: { makeDocument(in: directory,
                                                                 format: format) }) {
                documents.append(url)
            }
        }
        guard !documents.isEmpty else { say("FIXTURE document : ÉCHEC"); return 1 }

        // Two PDFs that both carry a text layer, so the merge and the text
        // extraction petals have something real to work on.
        var pdfs: [URL] = []
        for (index, source) in documents.prefix(2).enumerated() {
            let target = directory.appendingPathComponent("fixture-\(index + 1).pdf")
            if let url = await MainActor.run(body: {
                PDFJobs.documentToPDF(source, paper: .a4, to: target)
            }) { pdfs.append(url) }
        }
        guard !pdfs.isEmpty else { say("FIXTURE PDF : ÉCHEC"); return 1 }
        // Each also carries a photo page, as a scanned document would. A PDF of
        // text alone has nothing to shrink, and the petals that only promise a
        // smaller file rightly write nothing for it.
        for pdf in pdfs where !appendPhotoPage(to: pdf) {
            say("FIXTURE PDF photo : ÉCHEC"); return 1
        }

        say("fixtures : \(image.lastPathComponent), \(tone.lastPathComponent), "
            + "\(clip.lastPathComponent), \(frame.lastPathComponent), "
            + documents.map(\.lastPathComponent).joined(separator: ", ")
            + ", \(pdfs.count) PDF")

        // An archive to unpack: two files with known contents, zipped.
        let archive = makeArchive(in: directory)
        if archive == nil { say("FIXTURE archive : ÉCHEC (zip)") }

        say("")
        say("=== GÉOMÉTRIE DE LA ROUE ===")
        if wants(4) { geometry(in: directory) }

        var matrix: [(MediaKind, [URL])] = [(.image, [image]),
                                            (.video, [clip]),
                                            (.audio, [tone]),
                                            (.sequence, [frame])]
        matrix += documents.map { (MediaKind.document, [$0]) }
        // The PDF ring gets both files at once: "Fusionner" needs two.
        matrix.append((.pdf, pdfs))
        if let archive { matrix.append((.archive, [archive])) }
        // A table both ways round: every data petal must work from either.
        if let (csv, json) = makeData(in: directory) {
            matrix.append((.data, [csv]))
            matrix.append((.data, [json]))
        } else {
            say("FIXTURE données : ÉCHEC")
            failures += 1
        }

        for (kind, fixtures) in matrix where wants(share(of: kind)) {
            say("")
            say("=== \(kind.label.uppercased()) — "
                + fixtures.map(\.lastPathComponent).joined(separator: " + ") + " ===")
            let detected = MediaKind.of(fixtures)
            check("type détecté = \(kind.label)", detected == kind)

            for ring in [Ring.convert, Ring.tools, Ring.actions] {
                for petal in ring.petals(for: kind) {
                    await fire(petal, ring: ring, on: fixtures, option: false)
                    for option in petal.options {
                        let variant = Petal(label: "\(petal.label) \(option.label)",
                                            sub: nil,
                                            action: option.action,
                                            enabled: petal.enabled)
                        await fire(variant, ring: ring, on: fixtures, option: true)
                    }
                }
            }
        }

        say("")
        say("=== VÉRIFICATIONS DE SORTIE ===")
        if wants(3) { await verify(image: image, tone: tone, in: directory.appendingPathComponent("checks")) }

        say("")
        say("=== PDF ===")
        if wants(3) {
            await pdfChecks(image: image, documents: documents,
                            in: directory.appendingPathComponent("pdf"))
        }

        say("")
        say("=== JUSTESSE DES ESTIMATIONS ===")
        if wants(3) {
            await accuracy(image: image, clip: clip, tone: tone,
                           in: directory.appendingPathComponent("est"))
        }

        say("")
        say("=== ICÔNES, PSD, GIF, ARCHIVES, RÉPÉTITION ===")
        if wants(4) {
            await newThings(image: image, archive: archive,
                            in: directory.appendingPathComponent("nouveau"))
        }

        say("")
        say("=== SÉLECTIONS MULTIPLES ET DOSSIERS ===")
        if wants(4) {
            dragDetectionChecks()
            await selectionChecks(image: image, document: documents[0], pdfs: pdfs,
                                  clip: clip, in: directory.appendingPathComponent("selection"))
        }

        say("")
        say("=== CLAVIER DANS LA ROUE ===")
        if wants(4) {
            keyboardChecks()
            await MainActor.run { wheelShieldChecks() }
            await navigationChecks()
            await heartChecks()
        }

        say("")
        say("=== TRANSCRIPTION ===")
        if wants(4) { await speechChecks(in: directory.appendingPathComponent("parole")) }

        say("")
        say("=== LECTURE À VOIX HAUTE ===")
        if wants(4) {
            await voiceChecks(documents: documents, pdfs: pdfs,
                              in: directory.appendingPathComponent("voix"))
        }

        say("")
        say("=== CSV, JSON, DATA URI ===")
        if wants(5) { await dataChecks(image: image, in: directory.appendingPathComponent("donnees")) }

        say("")
        say("=== ÉTAGÈRE, RECETTES, DOSSIERS SURVEILLÉS ===")
        if wants(4) { await shelfAndFolders(image: image, in: directory.appendingPathComponent("etagere")) }

        say("")
        say("=== MISE À JOUR ===")
        if wants(4) {
            updateChecks()
            await MainActor.run { notesScrollChecks() }
        }

        say("")
        say("=== LES DEUX LANGUES ===")
        if wants(5) { languageChecks() }

        say("")
        say("=== LE PRESSE-PAPIER ===")
        if wants(5) { await clipboardChecks(image, in: directory.appendingPathComponent("presse-papier")) }

        say("")
        say("=== PAGES WEB, RENDUES PAR WEBKIT ===")
        if wants(4) { await webChecks(in: directory.appendingPathComponent("web")) }

        say("")
        say("=== OUVERTURE AU DÉMARRAGE ===")
        if wants(4) { await loginChecks() }

        say("")
        // L'échelle de l'écran est dite à voix haute parce qu'elle a déjà
        // menti : les captures WebKit sortaient à la taille demandée
        // multipliée par elle, la CI tournait en 1x et ne voyait rien, et un
        // Mac Retina rendait tout en double. Un bilan vert ne veut rien dire
        // si on ne sait pas sur quelle échelle il a tourné.
        let factor = NSScreen.main?.backingScaleFactor ?? 0
        say("=== DESSINS VECTORIELS (SVG) — écran \(factor)x ===")
        if wants(4) { await vectorChecks(in: directory.appendingPathComponent("vectoriel")) }

        say("")
        say("=== LES DIX CONSTATS DE L'AUDIT ===")
        if wants(4) { await auditChecks(in: directory.appendingPathComponent("audit")) }

        say("")
        say("=== LES ORIGINAUX ===")
        if wants(4) { originalsPolicy(in: directory.appendingPathComponent("corbeille")) }
        if touchedSources.isEmpty {
            check("aucun fichier source modifié ou supprimé", true)
        } else {
            for line in touchedSources { say("  ! \(line)") }
            check("aucun fichier source modifié ou supprimé", false)
        }

        say("")
        say("bilan : \(passes) ok, \(failures) échec, \(skips) ignoré")
        return failures == 0 ? 0 : 1
    }

    // MARK: - Checks

    private static func check(_ name: String, _ condition: Bool) {
        if condition {
            passes += 1
            say("  ✓ \(name)")
        } else {
            failures += 1
            say("  ✗ \(name)")
        }
    }

    private static func fire(_ petal: Petal, ring: Ring,
                             on urls: [URL], option: Bool) async {
        let marker = option ? "  ·" : "  —"
        let name = "\(ring.title)/\(petal.label)"

        // Anything that puts something in front of the user cannot be fired by
        // a test: a share sheet, an open panel and a launched Terminal would
        // all sit there waiting.
        switch petal.action {
        case .reveal:
            skips += 1
            say("\(marker) \(name) : ignoré (ouvrirait le Finder)")
            return
        case .airDrop:
            skips += 1
            say("\(marker) \(name) : ignoré (ouvrirait la feuille de partage)")
            return
        case .moveTo:
            skips += 1
            say("\(marker) \(name) : ignoré (ouvrirait le sélecteur de dossier)")
            return
        case .terminal:
            skips += 1
            say("\(marker) \(name) : ignoré (lancerait Terminal)")
            return
        case .shelve:
            // Harmless, but it would leave the test fixtures on the user's own
            // shelf. Checked on its own instead.
            skips += 1
            say("\(marker) \(name) : ignoré (testé à part, pour ne pas polluer l'étagère)")
            return
        case .speak:
            // Several seconds of synthesis per option and per fixture, for
            // nothing the dedicated check does not already cover.
            skips += 1
            say("\(marker) \(name) : ignoré (testé à part)")
            return
        case .transcribe:
            // The tone fixture is a sine wave: "no speech recognised" is the
            // right answer, not a failure. Tested on its own, on a file that
            // actually says something.
            skips += 1
            say("\(marker) \(name) : ignoré (testé à part, sur un fichier parlé)")
            return
        default:
            break
        }
        guard petal.enabled else {
            skips += 1
            say("\(marker) \(name) : ignoré (indisponible sur cette machine)")
            return
        }

        // Fingerprint every input before the petal runs, so "it only writes
        // beside the source" is measured rather than asserted.
        let before = urls.map { ($0, fingerprint($0)) }

        let started = Date()
        let outcome = await Converter.execute(petal, on: urls, report: { _ in })
        let elapsed = String(format: "%.2f s", Date().timeIntervalSince(started))

        for (url, mark) in before where fingerprint(url) != mark {
            touchedSources.append("\(name) → \(url.lastPathComponent)")
        }

        if outcome.failed == 0, outcome.done > 0 {
            passes += 1
            say("  ✓ \(name) : \(outcome.message) [\(elapsed)]")
        } else {
            failures += 1
            say("  ✗ \(name) : \(outcome.message) [\(elapsed)]")
        }
    }

    /// "Trash" has to mean the Trash: the file leaves its folder but stays
    /// recoverable. Cleans up after itself so the user's Trash is left as found.
    /// The ten findings of the December 2026 audit, each with the check that
    /// would have caught it.
    ///
    /// One of the ten has no test here and says so: n°1, the shared queue, is
    /// fixed by making the bug unrepresentable -- `drain()` no longer takes a
    /// recipe, it reads the one stapled to the file it just picked up -- and
    /// there is nothing left to assert that the type does not already enforce.
    private static func auditChecks(in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // --- n°2 : la corbeille suit ce qui a été consommé, pas le glisser ---
        if let frame = makeSequence(in: root, named: "prise") {
            let whole = FrameSequence.detect(from: [frame])
            check("une image glissée tire toute la séquence (11 images)",
                  whole?.count == 11)
            let petal = Petal(label: "PNG", sub: nil,
                              action: .sequenceStills(type: .png, deep: false))
            let outcome = await Converter.execute(petal, on: [frame], report: { _ in })
            check("la séquence dit avoir consommé ses 11 images, pas la seule glissée",
                  outcome.consumed?.count == 11)
            // Compared on the resolved path: the frames come back from
            // `contentsOfDirectory`, which spells a URL its own way, and two
            // URLs for one file are not equal to each other.
            let dragged = frame.resolvingSymlinksInPath().standardizedFileURL.path
            check("et le fichier glissé est bien l'un des onze",
                  outcome.consumed?.contains {
                      $0.resolvingSymlinksInPath().standardizedFileURL.path == dragged
                  } == true)
        } else {
            check("fixture séquence pour l'audit", false)
        }

        // Un pétale qui n'avale rien de plus ne dit rien : la politique des
        // originaux retombe alors sur ce qui a été glissé, comme avant.
        let plain = await Converter.execute(
            Petal(label: "chemin", sub: nil, action: .copyPath),
            on: [root], report: { _ in })
        check("un pétale ordinaire ne déclare rien de consommé", plain.consumed == nil)

        // --- n°3 : plafond de décompression, et liens qui s'échappent -------
        check("une archive d'1 Mo ne peut pas dépasser 2 Go",
              Archives.unpackLimit(forArchiveOf: 1_000_000) == 2_000_000_000)
        check("une archive d'1 Go a droit à 200 Go",
              Archives.unpackLimit(forArchiveOf: 1_000_000_000) == 200_000_000_000)

        let packed = root.appendingPathComponent("liens")
        try? FileManager.default.createDirectory(at: packed, withIntermediateDirectories: true)
        try? "vrai".write(to: packed.appendingPathComponent("vrai.txt"),
                          atomically: true, encoding: .utf8)
        try? FileManager.default.createSymbolicLink(
            atPath: packed.appendingPathComponent("evade").path,
            withDestinationPath: "/etc/hosts")
        try? FileManager.default.createSymbolicLink(
            atPath: packed.appendingPathComponent("interne").path,
            withDestinationPath: "vrai.txt")
        let tarball = root.appendingPathComponent("liens.tar")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-cf", tarball.path, "-C", packed.path, "."]
        tar.standardOutput = FileHandle.nullDevice
        tar.standardError = FileHandle.nullDevice
        try? tar.run()
        tar.waitUntilExit()

        let unpackTo = root.appendingPathComponent("deballe")
        try? FileManager.default.createDirectory(at: unpackTo, withIntermediateDirectories: true)
        if case let .ok(folder, _) = Archives.extract(tarball, to: unpackTo) {
            check("le lien qui sort du dossier est retiré",
                  !FileManager.default.fileExists(
                      atPath: folder.appendingPathComponent("evade").path))
            check("le lien qui reste dedans est gardé",
                  (try? folder.appendingPathComponent("interne")
                      .resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true)
            check("et le vrai fichier est intact",
                  (try? String(contentsOf: folder.appendingPathComponent("vrai.txt"),
                               encoding: .utf8)) == "vrai")
        } else {
            check("extraire l'archive à liens", false)
        }

        // --- n°4 : pas d'outil pris dans un dossier ouvert à tout le monde --
        let binDir = root.appendingPathComponent("bin")
        try? FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let tool = binDir.appendingPathComponent("ffmpeg")
        try? "#!/bin/sh\nexit 0\n".write(to: tool, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                               ofItemAtPath: tool.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                               ofItemAtPath: binDir.path)
        check("un outil dans un dossier normal est accepté",
              Converter.trustworthyTool(at: tool.path))
        try? FileManager.default.setAttributes([.posixPermissions: 0o777],
                                               ofItemAtPath: binDir.path)
        check("le même dans un dossier ouvert à tous est refusé",
              !Converter.trustworthyTool(at: tool.path))
        try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                               ofItemAtPath: binDir.path)
        try? FileManager.default.setAttributes([.posixPermissions: 0o777],
                                               ofItemAtPath: tool.path)
        check("un binaire que tous peuvent réécrire est refusé",
              !Converter.trustworthyTool(at: tool.path))
        check("ffmpeg n'est jamais cherché ailleurs que dans trois dossiers connus",
              Converter.ffmpegPath.map {
                  $0.hasPrefix("/opt/homebrew/") || $0.hasPrefix("/usr/local/")
                      || $0.hasPrefix("/opt/local/") || $0.contains(".app/")
              } ?? true)

        // --- n°5 : un nom de fichier n'est pas une option de zip ------------
        let zipDir = root.appendingPathComponent("zip")
        try? FileManager.default.createDirectory(at: zipDir, withIntermediateDirectories: true)
        let hostile = zipDir.appendingPathComponent("-T.txt")
        let ordinary = zipDir.appendingPathComponent("normal.txt")
        try? "piege".write(to: hostile, atomically: true, encoding: .utf8)
        try? "sage".write(to: ordinary, atomically: true, encoding: .utf8)
        let zipped = await Converter.execute(
            Petal(label: "ZIP", sub: nil, action: .zip),
            on: [hostile, ordinary], report: { _ in })
        check("zipper un fichier nommé « -T.txt » réussit", zipped.failed == 0)
        if let archive = produced(in: zipDir, ext: "zip", excluding: nil),
           let inside = Archives.list(archive) {
            check("et les deux fichiers sont bien dedans", inside.count == 2)
            check("le nom piégé est traité comme un chemin",
                  inside.contains { $0.hasSuffix("-T.txt") })
        } else {
            check("relire le zip produit", false)
        }

        // --- n°6 : le script de bascule -------------------------------------
        let script = Updater.swapScript()
        check("le script ne contient aucun chemin en dur",
              !script.contains("/Applications") && !script.contains(".app\""))
        check("il reçoit ses trois valeurs en arguments",
              script.contains("pid=$1") && script.contains("installed=$2")
                  && script.contains("staged=$3"))
        check("et il remet l'app en place si la bascule échoue",
              script.contains("mv \"$installed.old\" \"$installed\""))

        // --- n°7 : une séquence n'est pas un fichier qui arrive -------------
        check("un .exr est vu comme une séquence, jamais comme un fichier seul",
              MediaKind.of(URL(fileURLWithPath: "/x/shot_0001.exr")) == .sequence)

        // --- n°8 : un dossier derrière un lien se déclenche ------------------
        let real = root.appendingPathComponent("reel")
        try? FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("raccourci")
        try? FileManager.default.removeItem(at: link)
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let landed = real.appendingPathComponent("arrive.txt")
        try? "x".write(to: landed, atomically: true, encoding: .utf8)
        check("un fichier du vrai dossier compte pour le dossier surveillé par lien",
              WatchedFolders.isInside(landed, folder: link))
        check("et l'inverse aussi",
              WatchedFolders.isInside(link.appendingPathComponent("arrive.txt"), folder: real))
        check("un fichier d'un sous-dossier ne compte pas",
              !WatchedFolders.isInside(
                  real.appendingPathComponent("dessous/arrive.txt"), folder: real))

        // --- n°9 : ce sont bien les plus anciennes entrées qui partent -------
        let savedHandled = WatchedFolders.handled
        WatchedFolders.handled = (0..<2100).map { "entree-\($0)" }
        let kept = WatchedFolders.handled
        check("l'historique est plafonné à 2000", kept.count == 2000)
        check("la plus récente est gardée", kept.last == "entree-2099")
        check("la plus ancienne est partie", !kept.contains("entree-0"))
        check("et celle juste sous le plafond est gardée", kept.first == "entree-100")
        WatchedFolders.handled = savedHandled

        // --- n°10 : un % dans le nom ne casse pas le motif ffmpeg -----------
        let tricky = FrameSequence(directory: URL(fileURLWithPath: "/x"),
                                   prefix: "rendu 50%_", ext: "exr", padding: 4,
                                   frames: [1], urls: [URL(fileURLWithPath: "/x/a.exr")])
        check("un % dans le préfixe est doublé pour ffmpeg",
              tricky.printfPattern == "rendu 50%%_%04d.exr")
        let normal = FrameSequence(directory: URL(fileURLWithPath: "/x"),
                                   prefix: "shot_", ext: "exr", padding: 4,
                                   frames: [1], urls: [URL(fileURLWithPath: "/x/a.exr")])
        check("et un préfixe ordinaire n'est pas touché",
              normal.printfPattern == "shot_%04d.exr")
    }

    /// Pages rendered by WebKit.
    ///
    /// What is really being tested is the difference with AppKit's text system,
    /// which already read HTML before this: the colour samples prove a layout
    /// happened, and the heading proves a script ran. Neither is true of the
    /// text reader, and both are the whole reason this exists.
    private static func webChecks(in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let page = root.appendingPathComponent("page.html")
        // 300 px of two coloured halves side by side, then a tall white filler
        // so the content is far taller than any viewport.
        let html = """
        <!doctype html><html><head><meta charset="utf-8">
        <link rel="stylesheet" href="http://127.0.0.1:9/interdit.css">
        <style>
          body { margin: 0; background: #FFFFFF; font-family: Helvetica, sans-serif; }
          .grid { display: grid; grid-template-columns: 1fr 1fr; }
          .left  { background: #2A5BC9; height: 300px; }
          .right { background: #0E5A3C; height: 300px; }
          h1 { margin: 0; font-size: 48px; }
          .tall { height: 1600px; }
        </style></head><body>
        <div class="grid"><div class="left"></div><div class="right"></div></div>
        <h1 id="t">pas encore</h1>
        <div class="tall"></div>
        <script>document.getElementById("t").textContent = "rendu par le moteur";</script>
        </body></html>
        """
        guard (try? html.write(to: page, atomically: true, encoding: .utf8)) != nil else {
            check("fixture page web", false); return
        }

        // --- La capture ------------------------------------------------------
        let shot = root.appendingPathComponent("capture.png")
        let rendered = await WebJobs.image(page, type: .png, width: 800, to: shot)
        guard rendered != nil else {
            check("rendre la page en PNG", false); return
        }
        check("la page sort en PNG", FileManager.default.fileExists(atPath: shot.path))
        // Capturée à 2x : 800 points de large font 1600 pixels.
        check("la capture est en 2x (1600 px pour 800 points)", pixelWidth(shot) == 1600)
        // Toute la hauteur, pas la seule fenêtre : 300 + le titre + 1600.
        let tall = (imageProperty(shot, kCGImagePropertyPixelHeight) ?? 0) > 1900 * 2
        check("la capture prend toute la page, pas la fenêtre", tall)

        // Le test qui compte : la grille CSS a bien été mise en page. Le lecteur
        // d'AppKit aurait mis les deux blocs l'un sous l'autre, donc à droite il
        // y aurait du blanc.
        let left = pixel(shot, x: 400, y: 300)
        let right = pixel(shot, x: 1200, y: 300)
        check("la moitié gauche est bleue — la grille CSS est mise en page",
              near(left, r: 0x2A, g: 0x5B, b: 0xC9))
        check("la moitié droite est verte, donc côte à côte et non l'une sous l'autre",
              near(right, r: 0x0E, g: 0x5A, b: 0x3C))

        // --- Le PDF d'une seule page ----------------------------------------
        let long = root.appendingPathComponent("page-entiere.pdf")
        let madeLong = await WebJobs.pdf(page, paper: nil, to: long)
        check("la page sort en PDF d'une seule page", madeLong != nil)
        if madeLong != nil, let document = PDFDocument(url: long) {
            check("le PDF « page entière » tient en une page", document.pageCount == 1)
            let bounds = document.page(at: 0)?.bounds(for: .mediaBox) ?? .zero
            check("et il a la hauteur du contenu, pas celle d'une feuille",
                  bounds.height > 1_900)
            // Le script a tourné : le lecteur de texte d'AppKit n'exécute rien.
            let text = document.string ?? ""
            check("le JavaScript de la page a tourné", text.contains("rendu par le moteur"))
            check("et l'état d'avant le script n'est plus là", !text.contains("pas encore"))
        } else if madeLong != nil {
            check("relire le PDF « page entière »", false)
        }

        // --- Le PDF paginé ---------------------------------------------------
        let a4 = root.appendingPathComponent("page-a4.pdf")
        let madeA4 = await WebJobs.pdf(page, paper: .a4, to: a4)
        check("la page sort en PDF A4", madeA4 != nil)
        if madeA4 != nil, let document = PDFDocument(url: a4) {
            check("le A4 est paginé, pas étiré sur une page", document.pageCount > 1)
            check("et ses pages sont au format A4", isA4(a4))
        } else if madeA4 != nil {
            check("relire le PDF A4", false)
        }

        // --- Le routage -------------------------------------------------------
        check("un .html est une page web, plus un document",
              MediaKind.of(page) == .web)
        check("un .docx reste un document",
              MediaKind.of(URL(fileURLWithPath: "/x/rapport.docx")) == .document)
        check("une capture ne consomme jamais la page",
              PetalAction.webImage(type: .png, width: 800).replacesSource == false)
        check("mais le PDF, si", PetalAction.webPDF(paper: .a4).replacesSource)
    }

    /// « Ouvrir au démarrage ».
    ///
    /// Rien ici n'enregistre quoi que ce soit : le premier test est justement
    /// que l'autotest ne pose pas un élément d'ouverture sur la machine de
    /// celui qui le lance.
    @MainActor private static func loginChecks() {
        let before = LoginItem.status
        let said = LoginItem.set(true)
        check("l'autotest n'enregistre aucun élément d'ouverture",
              LoginItem.status == before)
        check("et il n'a rien à dire à ce sujet", said == nil)

        // Là où un élément d'ouverture peut compter trouver l'app.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        check("dans /Applications, c'est bon",
              LoginItem.isInstalled(URL(fileURLWithPath: "/Applications/Myosotis.app")))
        check("dans les Applications de l'utilisateur aussi",
              LoginItem.isInstalled(
                URL(fileURLWithPath: home + "/Applications/Myosotis.app")))
        check("construite dans dist/, non",
              !LoginItem.isInstalled(
                URL(fileURLWithPath: "/Volumes/DEV/Dev/Rosace/dist/Myosotis.app")))
        check("dans les téléchargements, non",
              !LoginItem.isInstalled(
                URL(fileURLWithPath: home + "/Downloads/Myosotis.app")))
        // Le piège du préfixe : un dossier qui commence par le même mot n'est
        // pas le bon dossier.
        check("et /ApplicationsOld n'est pas /Applications",
              !LoginItem.isInstalled(
                URL(fileURLWithPath: "/ApplicationsOld/Myosotis.app")))
        check("le dossier lui-même n'est pas une app installée",
              !LoginItem.isInstalled(URL(fileURLWithPath: "/Applications")))
    }

    /// SVG, which ImageIO cannot read at all.
    ///
    /// The README listed it as missing from the first version. What was missing
    /// was never the format -- WebKit has drawn SVG for twenty years -- it was
    /// the admission that an SVG is not a bitmap and the ring has to ask at
    /// what size.
    private static func vectorChecks(in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let drawing = root.appendingPathComponent("marque.svg")
        // 100 x 50. Half of it painted, half of it nothing: one sample proves
        // the drawing was drawn, the other proves the nothing stayed nothing.
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="100" height="50" viewBox="0 0 100 50">
          <rect x="0" y="0" width="50" height="50" fill="#2A5BC9"/>
        </svg>
        """
        guard (try? svg.write(to: drawing, atomically: true, encoding: .utf8)) != nil else {
            check("fixture SVG", false); return
        }

        // --- Le routage, qui est la vraie correction -------------------------
        check("un .svg est un dessin vectoriel", MediaKind.of(drawing) == .vector)
        check("et plus une image, où ImageIO n'en lisait aucun",
              MediaKind.of(drawing) != .image)

        // --- À sa taille d'origine -------------------------------------------
        let one = root.appendingPathComponent("un.png")
        let madeOne = await WebJobs.rasterize(drawing, type: .png, width: nil,
                                              scale: 1, to: one)
        check("le SVG sort en PNG", madeOne != nil)
        check("à l'échelle 1, il fait ses 100 px", pixelWidth(one) == 100)
        check("et ses 50 px de haut",
              imageProperty(one, kCGImagePropertyPixelHeight) == 50)
        check("la moitié peinte est bleue — le dessin est vraiment dessiné",
              near(pixel(one, x: 25, y: 25), r: 0x2A, g: 0x5B, b: 0xC9))
        check("la moitié vide est restée transparente",
              alpha(one, x: 75, y: 25) == 0)
        check("et la moitié peinte, elle, est opaque",
              alpha(one, x: 25, y: 25) == 255)

        // --- Les autres tailles ------------------------------------------------
        let two = root.appendingPathComponent("deux.png")
        _ = await WebJobs.rasterize(drawing, type: .png, width: nil, scale: 2, to: two)
        check("à l'échelle 2, il fait 200 px", pixelWidth(two) == 200)

        let three = root.appendingPathComponent("trois.png")
        _ = await WebJobs.rasterize(drawing, type: .png, width: nil, scale: 3, to: three)
        check("à l'échelle 3, il fait 300 px", pixelWidth(three) == 300)

        let fixed = root.appendingPathComponent("fixe.png")
        _ = await WebJobs.rasterize(drawing, type: .png, width: 256, scale: 1, to: fixed)
        check("à une largeur demandée, il fait exactement 256 px",
              pixelWidth(fixed) == 256)
        check("et il garde ses proportions : 128 px de haut",
              imageProperty(fixed, kCGImagePropertyPixelHeight) == 128)

        // --- JPG, qui n'a pas de transparence ----------------------------------
        let jpg = root.appendingPathComponent("plat.jpg")
        let madeJpg = await WebJobs.rasterize(drawing, type: .jpeg, width: 200,
                                              scale: 1, to: jpg)
        check("le SVG sort aussi en JPG", madeJpg != nil)
        check("et le JPG est bien un JPG", imageType(jpg) == "public.jpeg")
        check("le JPG demandé à 200 px fait 200 px", pixelWidth(jpg) == 200)
        // Ce que devient la transparence quand le format n'en a pas. Le README
        // annonce « fond blanc » : si ce n'est pas blanc, c'est le README qui
        // a tort, et il faut le savoir plutôt que de le répéter.
        check("et sa moitié vide est blanche, comme annoncé",
              near(pixel(jpg, x: 150, y: 50), r: 255, g: 255, b: 255, slack: 6))

        // --- Le PDF, qui doit rester vectoriel ---------------------------------
        let pdf = root.appendingPathComponent("dessin.pdf")
        let madePdf = await WebJobs.pdf(drawing, paper: nil, to: pdf)
        check("le SVG sort en PDF", madePdf != nil)
        if madePdf != nil {
            check("le PDF du dessin tient en une page",
                  PDFDocument(url: pdf)?.pageCount == 1)
            // La pétale dit « toujours vectoriel » : il faut donc le vérifier,
            // pas le promettre. Un PDF qui aurait pixellisé le dessin porterait
            // une image dans ses ressources.
            let bytes = (try? Data(contentsOf: pdf)) ?? Data()
            let text = String(decoding: bytes, as: UTF8.self)
            check("et il ne contient aucune image pixellisée",
                  !text.contains("/Subtype /Image") && !text.contains("/Subtype/Image"))
        }
    }

    /// The alpha at a pixel. Transparency is the one property an SVG is most
    /// often kept for, so it gets its own reader.
    private static func alpha(_ url: URL, x: Int, y: Int) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              x < image.width, y < image.height else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &bytes, width: 1, height: 1,
                                      bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: -x, y: -(image.height - y - 1),
                                       width: image.width, height: image.height))
        return Int(bytes[3])
    }

    /// What a written file actually is, read back from the file itself rather
    /// than from its extension.
    private static func imageType(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceGetType(source) as String?
    }

    /// The colour at a pixel, for checking that something was actually drawn
    /// where a layout engine would have drawn it.
    private static func pixel(_ url: URL, x: Int, y: Int) -> (r: Int, g: Int, b: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        guard x < image.width, y < image.height else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &bytes, width: 1, height: 1,
                                      bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: -x, y: -(image.height - y - 1),
                                       width: image.width, height: image.height))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    /// Colour comparison with room for the one or two levels a renderer moves.
    private static func near(_ sample: (r: Int, g: Int, b: Int)?,
                             r: Int, g: Int, b: Int, slack: Int = 6) -> Bool {
        guard let sample else { return false }
        return abs(sample.r - r) <= slack && abs(sample.g - g) <= slack
            && abs(sample.b - b) <= slack
    }

    private static func originalsPolicy(in root: URL) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let victim = root.appendingPathComponent("myosotis-test-original.txt")
        guard (try? "jetable".write(to: victim, atomically: true, encoding: .utf8)) != nil
        else {
            check("fichier de test créé", false)
            return
        }

        var landed: NSURL?
        do {
            try FileManager.default.trashItem(at: victim, resultingItemURL: &landed)
        } catch {
            check("mise à la corbeille", false)
            return
        }

        check("l'original quitte son dossier",
              !FileManager.default.fileExists(atPath: victim.path))
        if let trashed = landed as URL? {
            check("il est dans la corbeille, pas détruit",
                  FileManager.default.fileExists(atPath: trashed.path))
            check("son contenu est intact",
                  (try? String(contentsOf: trashed, encoding: .utf8)) == "jetable")
            try? FileManager.default.removeItem(at: trashed)   // leave no mess
        } else {
            check("la corbeille rend l'emplacement du fichier", false)
        }

        // And the petals that must never consume their source, whatever the
        // setting: you still want the video after pulling a still out of it.
        check("« image fixe » ne touche pas la vidéo",
              PetalAction.avStillFrame.replacesSource == false)
        check("« planche contact » ne touche pas la séquence",
              PetalAction.sequenceContactSheet.replacesSource == false)
        check("« 1re page » ne touche pas le PDF",
              PetalAction.pdfPages(type: .png, dpi: 150, onlyFirst: true)
                  .replacesSource == false)
        check("« copier le chemin » ne touche rien",
              PetalAction.copyPath.replacesSource == false)
        check("mais JPG remplace bien sa source",
              PetalAction.image(type: .jpeg, quality: 0.9, maxWidth: nil,
                                stripMetadata: false).replacesSource)
    }

    /// The six features added in this pass. RAW is the exception and is called
    /// out as untested, because no raw file exists on this machine to try.
    private static func newThings(image: URL, archive: URL?, in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // --- Icon sets -------------------------------------------------------
        if IconJobs.canWrite(ico: false) {
            if let icns = IconJobs.run(image, ico: false) {
                check("ICNS écrit", FileManager.default.fileExists(atPath: icns.path))
                // iconutil gives the full set, 1024 included; ImageIO's own
                // writer stops at 512. Either is correct -- say which ran.
                let widest = largestWidth(icns)
                let faces = imageCount(icns)
                if widest == 1024 {
                    check("ICNS complet par iconutil : 1024 px, \(faces) faces", faces >= 7)
                } else {
                    check("ICNS de secours par ImageIO : 512 px max, "
                          + "\(IconJobs.icnsFallbackSizes.count) tailles",
                          widest == 512 && faces == IconJobs.icnsFallbackSizes.count)
                }
                try? FileManager.default.removeItem(at: icns)
            } else {
                check("ICNS écrit", false)
            }
        } else {
            skips += 1
            say("  · ICNS : ignoré (ImageIO n'écrit pas com.apple.icns ici)")
        }

        if IconJobs.canWrite(ico: true) {
            if let ico = IconJobs.run(image, ico: true) {
                check("ICO contient \(IconJobs.icoSizes.count) tailles",
                      imageCount(ico) == IconJobs.icoSizes.count)
                try? FileManager.default.removeItem(at: ico)
            } else {
                check("ICO écrit", false)
            }
        } else {
            skips += 1
            say("  · ICO : ignoré (ImageIO n'écrit pas com.microsoft.ico ici)")
        }

        // --- PSD -------------------------------------------------------------
        if Converter.canWrite(.psd) {
            if let psd = await alone(.image(type: .psd, quality: 1.0, maxWidth: nil,
                                            stripMetadata: false),
                                     on: image, named: "psd", in: root, ext: "psd") {
                check("PSD relu par ImageIO", imageCount(psd) >= 1)
                check("PSD garde la largeur de la source",
                      pixelWidth(psd) == pixelWidth(image))
            } else {
                check("PSD écrit", false)
            }
        } else {
            skips += 1
            say("  · PSD : ignoré (ImageIO n'écrit pas com.adobe.photoshop-image ici)")
        }

        // --- Animated GIF, written by ImageIO, no ffmpeg ---------------------
        let frames = root.appendingPathComponent("gif")
        try? FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        var stills: [URL] = []
        for index in 0..<4 {
            let url = frames.appendingPathComponent("f\(index).png")
            if let shade = gradient(width: 160, height: 120, bits: 8),
               write(shade, to: url, type: "public.png") { stills.append(url) }
        }
        if stills.count == 4 {
            let target = frames.appendingPathComponent("out.gif")
            if let gif = GIFJobs.fromImages(stills, fps: 10, width: 120, to: target) {
                check("GIF natif écrit (sans ffmpeg)",
                      FileManager.default.fileExists(atPath: gif.path))
                check("le GIF a ses 4 images", imageCount(gif) == 4)
                check("il boucle à l'infini", gifLoopCount(gif) == 0)
                // 10 i/s asked for, and GIF delays are hundredths of a second.
                check("le délai vaut 0,10 s", gifDelay(gif).map {
                    abs($0 - 0.10) < 0.005 } ?? false)
                check("il est réduit à 120 px", pixelWidth(gif) == 120)
            } else {
                check("GIF natif écrit (sans ffmpeg)", false)
            }
        } else {
            check("images de test du GIF", false)
        }

        // --- Archives --------------------------------------------------------
        if let archive {
            check("une archive est bien détectée comme archive",
                  MediaKind.of(archive) == .archive)
            check("un .gz seul n'est pas une archive",
                  !Archives.handles(URL(fileURLWithPath: "/x/photo.gz")))
            check("mais un .tar.gz en est une",
                  Archives.handles(URL(fileURLWithPath: "/x/sauvegarde.tar.gz")))

            if let entries = Archives.list(archive) {
                check("lister donne 2 fichiers", entries.count == 2)
            } else {
                check("lister l'archive", false)
            }

            let into = root.appendingPathComponent("extrait")
            try? FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
            if case let .ok(folder, count) = Archives.extract(archive, to: into) {
                check("extraire sort 2 fichiers", count == 2)
                let one = folder.appendingPathComponent("un.txt")
                check("le contenu extrait est intact",
                      (try? String(contentsOf: one, encoding: .utf8)) == "premier")
                // Twice in a row must not overwrite the first unpacking.
                if case let .ok(again, _) = Archives.extract(archive, to: into) {
                    check("extraire deux fois ne recouvre rien", again.path != folder.path)
                } else {
                    check("extraire deux fois", false)
                }
            } else {
                check("extraire l'archive", false)
            }
        } else {
            check("fixture archive", false)
        }

        // --- RAW: routing only. Nothing to develop here. ---------------------
        check("un .cr2 part vers l'anneau RAW",
              MediaKind.of(URL(fileURLWithPath: "/x/IMG_0001.cr2")) == .raw)
        check("un .arw aussi",
              MediaKind.of(URL(fileURLWithPath: "/x/DSC00001.arw")) == .raw)
        check("un .jpg reste une image",
              MediaKind.of(URL(fileURLWithPath: "/x/photo.jpg")) == .image)
        check("l'anneau RAW a ses pétales", !Ring.convert.petals(for: .raw).isEmpty)
        skips += 1
        say("  · RAW développé : NON TESTÉ — aucun fichier raw sur cette machine")

        // --- Repeating the last action ---------------------------------------
        // This writes to the real preferences, so put back whatever was there.
        let saved = LastActions.stored
        defer { LastActions.stored = saved }

        let first = Ring.convert.petals(for: .image)[0]
        LastActions.stored = LastAction(ring: "convert", kind: "image",
                                        index: 0, option: nil, label: first.label)
        check("la dernière action se retrouve",
              LastActions.petal(for: .image)?.label == first.label)
        check("elle ne s'offre pas sur un autre type",
              LastActions.petal(for: .video) == nil)

        LastActions.stored = LastAction(ring: "convert", kind: "image",
                                        index: 0, option: nil, label: "ÉTIQUETTE PÉRIMÉE")
        check("un enregistrement périmé est écarté",
              LastActions.petal(for: .image) == nil)

        LastActions.stored = LastAction(ring: "convert", kind: "image",
                                        index: 999, option: nil, label: "x")
        check("un index hors anneau est écarté",
              LastActions.petal(for: .image) == nil)

        if let option = first.options.first {
            LastActions.stored = LastAction(ring: "convert", kind: "image",
                                            index: 0, option: 0,
                                            label: "\(first.label) \(option.label)")
            check("un réglage se retrouve aussi",
                  LastActions.petal(for: .image)?.label == "\(first.label) \(option.label)")
        }

        // The heart answers only when there is something to repeat. The view
        // lives on the main actor, so the three hits are taken there.
        let hits = await MainActor.run { () -> (WheelView.Hit, WheelView.Hit, WheelView.Hit) in
            let middle = CGPoint(x: WheelView.diameter / 2, y: WheelView.diameter / 2)
            let view = WheelView(frame: NSRect(x: 0, y: 0, width: WheelView.diameter,
                                               height: WheelView.diameter))
            view.petals = Ring.convert.petals(for: .image)
            view.repeatLabel = nil
            let inert = view.hit(at: middle)
            view.repeatLabel = first.label
            let active = view.hit(at: middle)
            let outside = view.hit(at: CGPoint(x: WheelView.diameter - 2, y: middle.y))
            return (inert, active, outside)
        }
        check("cœur inerte : relâcher au centre ferme la roue", hits.0 == .none)
        check("cœur actif : relâcher au centre répète", hits.1 == .hub)
        check("hors de la roue, c'est toujours une annulation", hits.2 == .none)
    }

    /// The key mapping, taken from key codes so it works on any layout. Built
    /// as real CGEvents, which is what the tap will hand it.
    /// The translation table is the whole of the English pass, so it gets the
    /// same treatment as the conversions: every entry checked, not spot-checked.
    private static func languageChecks() {
        let before = Loc.preference
        defer { Loc.preference = before }

        // 1. Every French value must carry the same format placeholders, in the
        //    same order, as its key. A mismatch is a crash in String(format:),
        //    not a cosmetic bug.
        func placeholders(_ text: String) -> [String] {
            var found: [String] = []
            var rest = Substring(text)
            while let at = rest.firstIndex(of: "%") {
                let after = rest.index(after: at)
                guard after < rest.endIndex else { break }
                let kind = rest[after]
                if kind != "%" { found.append("%\(kind)") }
                rest = rest[rest.index(after: after)...]
            }
            return found
        }
        var mismatched: [String] = []
        for (key, value) in Loc.french where placeholders(key) != placeholders(value) {
            mismatched.append(key)
        }
        if mismatched.isEmpty {
            check("les \(Loc.french.count) traductions gardent les mêmes %@ et %d", true)
        } else {
            for key in mismatched.sorted() { say("  ! \(key)") }
            check("les traductions gardent les mêmes %@ et %d", false)
        }

        // 2. No empty translation, and none left identical to the English when
        //    the two languages really differ. Deliberate pass-throughs ("remux",
        //    "Mono", "1 s") are listed, so a forgotten one cannot hide among them.
        let sameInBoth: Set<String> = [
            "audio", "document", "remux", "review", "contact", "compact", "Image", "scans · 150 dpi",
            "1 s", "2 s", "image", "Actions", "ZIP → %@", "%@ → %@ · %d images",
            "%@ → %d images", "GIF %d images", "%@ %d %%", "GIF %d/%d",
            "GIF → %@", "GIF → %@ · %d images", "PDF %@ → %@ · %d page(s)",
            "Terminal → %@", "archive", "OK", "Version %@",
        ]
        var suspicious: [String] = []
        for (key, value) in Loc.french {
            if value.isEmpty { suspicious.append("vide : \(key)"); continue }
            if value == key && !sameInBoth.contains(key) {
                suspicious.append("non traduite : \(key)")
            }
        }
        if suspicious.isEmpty {
            check("aucune traduction vide ni oubliée", true)
        } else {
            for line in suspicious.sorted() { say("  ! \(line)") }
            check("aucune traduction vide ni oubliée", false)
        }

        // 3. Resolution. `.system` must land on a real language, and the two
        //    explicit choices must stick.
        Loc.preference = .system
        check("« suivre le système » donne une vraie langue", Loc.resolved != .system)
        Loc.preference = .en
        check("l'anglais reste l'anglais", Loc.resolved == .en && L("Convert") == "Convert")
        Loc.preference = .fr
        check("le français est servi", Loc.resolved == .fr && L("Convert") == "Convertir")
        check("une clé absente retombe sur l'anglais", L("Not A Key") == "Not A Key")
        check("les arguments sont placés",
              L("Move %d files to…", 3) == "Déplacer 3 fichiers vers…")

        // 4. Every label the user can actually read, in both languages: a petal
        //    whose label never reached the table would show English in French.
        var untranslatedLabels: [String] = []
        for kind in [MediaKind.image, .video, .audio, .sequence, .document,
                     .pdf, .data, .raw, .archive, .other] {
            for ring in [Ring.convert, .tools, .actions] {
                for petal in ring.petals(for: kind) {
                    Loc.preference = .en
                    let english = (petal.label, petal.sub)
                    Loc.preference = .fr
                    let french = (petal.label, petal.sub)
                    if english.0.isEmpty || french.0.isEmpty {
                        untranslatedLabels.append("vide : \(kind.rawValue)/\(ring.id)")
                    }
                    _ = english; _ = french
                }
            }
        }
        if untranslatedLabels.isEmpty {
            check("toutes les pétales ont un libellé dans les deux langues", true)
        } else {
            for line in untranslatedLabels { say("  ! \(line)") }
            check("toutes les pétales ont un libellé dans les deux langues", false)
        }

        // 5. The surfaces that read a stored value rather than a literal.
        Loc.preference = .fr
        var indirect: [String] = []
        for theme in Theme.all where theme.label == theme.name {
            indirect.append("thème : \(theme.name)")
        }
        for lang in Lang.allCases where lang.label.isEmpty {
            indirect.append("langue : \(lang.rawValue)")
        }
        for policy in OriginalPolicy.allCases where policy.label.isEmpty {
            indirect.append("originaux : \(policy.rawValue)")
        }
        for style in CornerStyle.allCases where style.label.isEmpty {
            indirect.append("angles : \(style.rawValue)")
        }
        if indirect.isEmpty {
            check("thèmes, langues, originaux et angles sont traduits", true)
        } else {
            for line in indirect { say("  ! \(line)") }
            check("thèmes, langues, originaux et angles sont traduits", false)
        }

        // 6. The watched-folder output name is localised, so the watcher has to
        //    ignore both spellings or a language switch becomes a loop.
        Loc.preference = .en
        let englishFolder = convertedFolderName
        Loc.preference = .fr
        let frenchFolder = convertedFolderName
        check("le dossier de sortie est traduit", englishFolder != frenchFolder)
        check("les deux noms de dossier sont ignorés par la surveillance",
              convertedFolderNames.contains(englishFolder)
              && convertedFolderNames.contains(frenchFolder))
    }

    /// Everything about updating that can be decided without a network: which
    /// version is newer, and what GitHub's answer actually says. The download
    /// and the signature gate are not exercised here -- they need a real
    /// release, and a test that fakes one would be testing the fake.
    /// The update dialog's notes must scroll all the way down. The text view
    /// once kept its first frame, and the scroll stopped at 260 points.
    @MainActor
    private static func notesScrollChecks() {
        let paragraph = "### Une section\n- une ligne de liste assez longue pour revenir à la ligne une fois\n"
        let notes = (0..<3).map { index in
            Updater.Note(version: "0.14.\(6 - index)",
                         text: String(repeating: paragraph, count: 12) + "Fin \(index).")
        }
        let scroll = UpdateController.notesView(notes)
        guard let document = scroll.documentView else {
            check("notes : une vue de texte dans la zone défilante", false); return
        }
        // Shown in a window off screen, as the dialog would show it.
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 440, height: 280),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(scroll)
        window.orderFrontRegardless()
        check("notes : TextKit 1, mis en page d'un coup",
              (document as? NSTextView)?.textLayoutManager == nil)
        window.displayIfNeeded()
        defer { window.orderOut(nil) }
        let visible = scroll.contentSize.height
        check(String(format: "notes : la vue grandit avec le texte (%.0f pt pour %.0f visibles)",
                     document.frame.height, visible),
              document.frame.height > visible * 3)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.frame.height - visible))
        scroll.reflectScrolledClipView(scroll.contentView)
        check("notes : on descend jusqu'à la dernière ligne",
              abs(scroll.contentView.bounds.maxY - document.frame.height) < 1)
        UpdateController.scrollToTop(scroll)
        check("notes : ouvertes en haut", scroll.contentView.bounds.origin.y == 0)
        check("notes : pas de curseur qui ferait défiler la vue",
              (document as? NSTextView)?.isSelectable == false)

        // The 80-column CHANGELOG reads as sentences, without its marks.
        let plain = UpdateController.plain("""
            ### Les **pages** web

            Un `.html` devient un genre
            à part, avec [ses pétales](https://x).

            - **PDF** — paginé par la
              machinerie d'impression.
            - PNG
            """)
        check("notes : texte brut, phrases recollées, marques ôtées",
              plain == "Les pages web\n\nUn .html devient un genre à part, avec ses pétales.\n\n"
                + "•  PDF — paginé par la machinerie d'impression.\n•  PNG")
    }

    private static func updateChecks() {
        check("0.11.0 est plus récent que 0.10.2", Updater.isNewer("0.11.0", than: "0.10.2"))
        check("l'inverse est faux", !Updater.isNewer("0.10.2", than: "0.11.0"))
        check("la même version n'est pas plus récente",
              !Updater.isNewer("0.10.2", than: "0.10.2"))
        // The one a string comparison gets wrong, which is the whole reason
        // this is not a string comparison.
        check("0.2.10 est plus récent que 0.2.9", Updater.isNewer("0.2.10", than: "0.2.9"))
        check("1.0.0 est plus récent que 0.99.99", Updater.isNewer("1.0.0", than: "0.99.99"))
        check("le « v » du tag est ignoré", Updater.isNewer("v0.11.0", than: "0.10.2"))
        check("une version plus courte se complète par des zéros",
              Updater.isNewer("0.11", than: "0.10.9") && !Updater.isNewer("0.10", than: "0.10.0"))

        func json(_ text: String) -> Data { Data(text.utf8) }

        let good = json("""
            {"tag_name":"v0.11.0","html_url":"https://github.com/x/y/releases/tag/v0.11.0",
             "draft":false,
             "assets":[{"name":"notes.txt","browser_download_url":"https://e/notes.txt"},
                       {"name":"Myosotis-0.11.0.zip","browser_download_url":"https://e/R.zip"}]}
            """)
        let release = Updater.release(fromJSON: good)
        check("la release se lit", release?.version == "0.11.0")
        check("le « v » tombe du numéro de version", release?.version.hasPrefix("v") == false)
        check("c'est bien le .zip qui est pris, pas le premier venu",
              release?.download.absoluteString == "https://e/R.zip")

        let draft = json("""
            {"tag_name":"v0.12.0","html_url":"https://e/t","draft":true,
             "assets":[{"name":"R.zip","browser_download_url":"https://e/R.zip"}]}
            """)
        check("un brouillon est ignoré", Updater.release(fromJSON: draft) == nil)

        let noZip = json("""
            {"tag_name":"v0.12.0","html_url":"https://e/t","draft":false,
             "assets":[{"name":"source.tar.gz","browser_download_url":"https://e/s.tgz"}]}
            """)
        check("une release sans .zip ne donne rien", Updater.release(fromJSON: noZip) == nil)
        check("du JSON qui n'en est pas ne donne rien",
              Updater.release(fromJSON: json("pas du json")) == nil)
        check("une réponse vide ne donne rien", Updater.release(fromJSON: Data()) == nil)

        // What the update brings: every version skipped, newest first, and
        // nothing that is not a version.
        let changelog = """
        # Journal des versions

        ---

        ## Pas encore publié

        Rien de sûr.

        ---

        ## 0.14.10 — build 30 · [release GitHub](https://example.invalid)

        **Dix.**

        ---

        ## 0.14.9 — build 29 · non publiée

        - neuf

        ---

        ## 0.14.8 — build 28

        Huit.

        ---

        ## L'audit

        Pas une version.
        """
        let skipped = Updater.notes(fromChangelog: changelog, after: "0.14.8", upTo: "0.14.10")
        check("le changelog donne les versions sautées, la plus récente d'abord",
              skipped.map(\.version) == ["0.14.10", "0.14.9"])
        check("le texte d'une version est le sien, sans séparateur",
              skipped.first?.text == "**Dix.**" && skipped.last?.text == "- neuf")
        check("ni « pas encore publié » ni l'audit ne passent pour une version",
              !skipped.contains { $0.text.contains("Rien de sûr") || $0.text.contains("Pas une version") })
        check("rien au-delà de la version proposée",
              Updater.notes(fromChangelog: changelog, after: "0.14.8", upTo: "0.14.9")
                .map(\.version) == ["0.14.9"])
        check("rien quand on est déjà à jour",
              Updater.notes(fromChangelog: changelog, after: "0.14.10", upTo: "0.14.10").isEmpty)

        // The self-test runs both ways: as the bare executable, and as the
        // binary inside the app. Outside a bundle there is no version to
        // compare -- an app with no version must never decide that everything
        // is newer than it. Inside one, it has to be the plist's.
        if let version = Updater.currentVersion {
            let plist = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            check("dans le bundle, la version est celle de l'Info.plist (\(version))",
                  version == plist && !version.isEmpty)
            check("et elle ne se croit pas plus récente qu'elle-même",
                  !Updater.isNewer(version, than: version))
        } else {
            check("hors bundle, aucune version installée", true)
        }

        // The gate is a literal, not something read from the running app: an
        // app that had already been replaced must not get to vouch for its own
        // replacement.
        check("l'exigence de signature nomme l'identifiant et le certificat",
              Updater.requirement.contains("dev.local.myosotis")
                  && Updater.requirement.contains("certificate leaf"))
    }

    /// The start of a file drag, step by step as macOS really does it: the
    /// pasteboard's count moves when it is *cleared*, the files come after, and
    /// writing them does not move the count again.
    private static func dragDetectionChecks() {
        let board = NSPasteboard(name: .init("myosotis-selftest-drag"))
        defer { board.releaseGlobally() }
        func files() -> Bool { !DragMonitor.fileURLs(on: board).isEmpty }
        let ten = (0..<10).map { URL(fileURLWithPath: "/tmp/f\($0).png") as NSURL }

        // Les fichiers du glisser précédent traînent encore.
        board.clearContents()
        board.writeObjects(ten)
        var watch = FileDragDetector()
        watch.press(count: board.changeCount)
        check("déplacer une fenêtre après un glisser de fichiers : pas un glisser de fichiers",
              !(0..<50).contains { watch.feed(count: board.changeCount, at: Double($0) * 0.01,
                                              hasFiles: files) } && !watch.active)

        watch.press(count: board.changeCount)
        board.clearContents()
        let early = watch.feed(count: board.changeCount, at: 1.00, hasFiles: files)
        board.writeObjects(ten)
        let late = watch.feed(count: board.changeCount, at: 1.02, hasFiles: files)
        check("presse-papiers vidé puis rempli : les fichiers sont vus quand ils arrivent",
              !early && late && watch.active)
        check("les 10 fichiers sont lus", DragMonitor.fileURLs(on: board).count == 10)

        watch.press(count: board.changeCount)
        board.clearContents()
        board.setString("du texte", forType: .string)
        check("glisser du texte : pas un glisser de fichiers",
              !(0..<300).contains { watch.feed(count: board.changeCount, at: Double($0) * 0.01,
                                               hasFiles: files) })
    }

    /// Ten files at once, folders, and selections that mix kinds.
    private static func selectionChecks(image: URL, document: URL, pdfs: [URL],
                                        clip: URL, in root: URL) async {
        let fm = FileManager.default
        try? fm.removeItem(at: root)
        func fill(_ name: String, _ files: [(URL, Int)]) -> (URL, [URL]) {
            let folder = root.appendingPathComponent(name)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var made: [URL] = []
            for (source, count) in files {
                for n in 0..<count {
                    let copy = folder.appendingPathComponent(
                        "\(source.deletingPathExtension().lastPathComponent)-\(n).\(source.pathExtension)")
                    try? fm.copyItem(at: source, to: copy)
                    made.append(copy)
                }
            }
            return (folder, made)
        }
        func count(_ folder: URL, _ ext: String) -> Int {
            ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { $0.hasSuffix("." + ext) }.count
        }
        func go(_ petal: Petal, _ urls: [URL]) async -> Converter.Outcome {
            let selection = Selection.of(urls)
            return await Converter.execute(petal, on: selection.targets(for: petal),
                                           report: { _ in })
        }

        // --- Dix fichiers -------------------------------------------------
        let (tenFolder, ten) = fill("dix", [(image, 10)])
        let compress = Ring.tools.petals(for: Selection.of(ten).kind)[0]
        var outcome = await go(compress, ten)
        check("compresser 10 images en écrit 10 (\(outcome.message))",
              outcome.done == 10 && outcome.failed == 0 && count(tenFolder, "jpg") == 10)

        let zip = Petal(label: "ZIP", sub: nil, action: .zip)
        outcome = await go(zip, ten)
        let zipped = tenFolder.appendingPathComponent("dix.zip")
        check("10 fichiers en ZIP : une archive de 10", outcome.failed == 0
              && Archives.list(zipped)?.count == 10)

        let (pdfFolder, tenPDF) = fill("dix-pdf", [(pdfs[0], 10)])
        outcome = await go(Ring.tools.petals(for: .pdf)[0], tenPDF)
        check("alléger 10 PDF en écrit 10 (\(outcome.message))",
              outcome.done == 10 && count(pdfFolder, "pdf") == 20)

        let (_, videos) = fill("trois-videos", [(clip, 3)])
        outcome = await go(Ring.tools.petals(for: .video)[1], videos)
        check("3 vidéos sous 25 Mo (\(outcome.message))",
              outcome.done == 3 && outcome.failed == 0)

        // --- Sélection mélangée -------------------------------------------
        // Le PDF en premier : c'est lui qui décidait pour tout le monde.
        let (_, mixed) = fill("melange", [(pdfs[0], 1), (image, 8), (document, 1)])
        let selection = Selection.of(mixed)
        check("8 images, 1 PDF, 1 texte : la roue des images", selection.kind == .image)
        check("les 2 autres sont laissés de côté",
              selection.files.count == 8 && selection.leftAside == 2)
        outcome = await go(compress, mixed)
        check("et les 8 images passent, sans échec",
              outcome.done == 8 && outcome.failed == 0)
        check("ZIP prend bien les 10", selection.targets(for: zip) == mixed)

        // --- Dossiers -----------------------------------------------------
        let (folder, _) = fill("photos", [(image, 4), (document, 1)])
        let inside = Selection.of([folder])
        check("un dossier de photos ouvre la roue des images", inside.kind == .image)
        outcome = await go(compress, [folder])
        check("et ses 4 photos sont compressées (\(outcome.message))",
              outcome.done == 4 && outcome.failed == 0 && count(folder, "jpg") == 4)
        check("ZIP prend le dossier lui-même", inside.targets(for: zip) == [folder])
        outcome = await go(zip, [folder])
        check("dossier en ZIP", outcome.failed == 0
              && fm.fileExists(atPath: root.appendingPathComponent("photos.zip").path))

        let empty = root.appendingPathComponent("vide")
        try? fm.createDirectory(at: empty, withIntermediateDirectories: true)
        let nothing = Selection.of([empty])
        check("un dossier vide n'ouvre que les actions",
              nothing.kind == .other && Ring.convert.petals(for: .other).allSatisfy {
                  $0.action.takesWholeSelection })
        check("pas de taille annoncée pour un dossier", SizeEstimator.sourceSize([folder]) == nil)

        // Deux plans déposés ensemble : le second était oublié sans un mot.
        if let a = makeSequence(in: root, named: "plan-a"),
           let b = makeSequence(in: root, named: "plan-b") {
            let shots = [a.deletingLastPathComponent(), b.deletingLastPathComponent()]
            outcome = await go(Ring.tools.petals(for: .sequence)[3], shots)
            check("deux dossiers de séquence : les deux sont traités",
                  Selection.of(shots).kind == .sequence && outcome.done == 2)
        }

        // La roue s'ouvre dans le rappel de la souris : un gros dossier ne doit
        // pas la figer, macOS coupe l'écoute après une seconde.
        let big = root.appendingPathComponent("gros")
        try? fm.createDirectory(at: big, withIntermediateDirectories: true)
        for n in 0..<3000 { fm.createFile(atPath: big.path + "/f\(n).jpg", contents: nil) }
        let started = Date()
        let bigSelection = Selection.of([big])
        let took = Date().timeIntervalSince(started)
        check("un dossier de 3000 fichiers s'ouvre vite (\(String(format: "%.0f", took * 1000)) ms)",
              bigSelection.files.count == 3000 && took < 0.4)
    }

    /// La roue fait écran : le glisser ne traverse plus vers Finder dessous.
    @MainActor private static func wheelShieldChecks() {
        let (wheelPanel, wheelView) = WheelController.makePanel()
        check("la roue ne laisse plus passer la souris", !wheelPanel.ignoresMouseEvents)
        check("son fond n'est pas tout à fait transparent (sinon il est traversé)",
              (wheelPanel.backgroundColor.usingColorSpace(.deviceRGB)?.alphaComponent ?? 0) > 0)
        check("elle prend les glisser de fichiers",
              wheelView.registeredDraggedTypes.contains(.fileURL))
    }

    private static func keyboardChecks() {
        // ⇧-clic pour étendre une sélection : la roue ne doit pas s'ouvrir.
        check("⇧-clic sans vrai glisser : pas de roue",
              !DragMonitor.mayOpen(fileDrag: false, heldAtPress: true, travel: 2))
        check("anciens fichiers du glisser précédent : pas de roue",
              !DragMonitor.mayOpen(fileDrag: false, heldAtPress: false, travel: 200))
        check("⇧ tenu au clic, petit tremblement : pas de roue",
              !DragMonitor.mayOpen(fileDrag: true, heldAtPress: true, travel: 6))
        check("⇧ tenu au clic, vrai glisser : la roue",
              DragMonitor.mayOpen(fileDrag: true, heldAtPress: true, travel: 40))
        check("glisser puis ⇧ : la roue, tout de suite",
              DragMonitor.mayOpen(fileDrag: true, heldAtPress: false, travel: 3))
        func key(_ code: CGKeyCode) -> DragMonitor.Key? {
            guard let event = CGEvent(keyboardEventSource: nil,
                                      virtualKey: code, keyDown: true) else { return nil }
            return DragMonitor.key(for: event)
        }
        check("← est une direction, pas un rang", key(123) == .left)
        check("→ aussi", key(124) == .right)
        check("↑ aussi", key(126) == .up)
        check("↓ aussi", key(125) == .down)
        check("Espace ouvre ou ferme les réglages", key(49) == .options)
        check("⇥ aussi", key(48) == .options)
        check("⏎ lance", key(36) == .commit)
        check("⏎ du pavé numérique aussi", key(76) == .commit)
        check("⎋ annule", key(53) == .cancel)
        check("une lettre ne fait rien (et n'est pas avalée)", key(0) == nil)

        // The Escape Myosotis posts itself comes back through the tap. Without the
        // marker it would read as the user cancelling, and the wheel would
        // close on every commit.
        guard let ours = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                                 virtualKey: 53, keyDown: true) else {
            check("Échap synthétique fabriqué", false)
            return
        }
        check("un Échap non marqué se lit comme une annulation",
              DragMonitor.key(for: ours) == .cancel
                  && ours.getIntegerValueField(.eventSourceUserData) == 0)
        ours.setIntegerValueField(.eventSourceUserData, value: DragMonitor.markerForTests)
        check("le nôtre porte sa marque",
              ours.getIntegerValueField(.eventSourceUserData) == DragMonitor.markerForTests)
    }

    /// The heart sits back from the petals by half a channel. That gap is the
    /// whole reason their inner outline is no longer painted over, so it is
    /// worth asserting rather than trusting two constants to stay in step.
    private static func heartChecks() async {
        let (radius, air) = await MainActor.run { () -> (CGFloat, CGFloat) in
            let view = WheelView(frame: NSRect(x: 0, y: 0,
                                               width: WheelView.diameter,
                                               height: WheelView.diameter))
            return (view.heartRadius, view.heartClearance)
        }
        say("")
        say("=== LE CŒUR DE LA ROUE ===")
        check("le cœur est en retrait (\(String(format: "%.1f", radius)) pt)",
              radius > 0 && radius < 62)
        check("il laisse l'air d'un demi-couloir (\(String(format: "%.1f", air)) pt)",
              abs(air - 4.5) < 0.0001)
    }

    /// The arrows read against the layout, which is the whole point: on the
    /// bottom petal, "next index" and "to the right on screen" are opposites.
    /// Aimed at the view's own angles, not at hand-written degrees.
    private static func navigationChecks() async {
        typealias Move = WheelController.Move
        let moves = await MainActor.run { () -> [String: Move?] in
            let view = WheelView(frame: NSRect(x: 0, y: 0,
                                               width: WheelView.diameter,
                                               height: WheelView.diameter))
            // Eight petals: 0 at the top, then clockwise, so 2 is to the
            // right, 4 at the bottom, 6 to the left.
            view.petals = (0..<8).map {
                Petal(label: "P\($0)", sub: nil, action: .copyPath)
            }
            var out: [String: Move?] = [:]
            @MainActor func record(_ name: String, _ petal: Int, _ key: DragMonitor.Key) {
                out[name] = WheelController.move(for: key,
                                                 atAngle: view.angle(ofPetal: petal),
                                                 inBand: false, in: view)
            }
            for (name, petal) in [("haut", 0), ("droite", 2), ("bas", 4), ("gauche", 6)] {
                record("\(name)←", petal, .left)
                record("\(name)→", petal, .right)
                record("\(name)↑", petal, .up)
                record("\(name)↓", petal, .down)
            }
            // A petal on the diagonal: no arrow points straight out of it.
            record("diag←", 1, .left)
            record("diag→", 1, .right)
            record("diag↑", 1, .up)
            record("diag↓", 1, .down)
            return out
        }

        func expect(_ name: String, _ expected: Move, _ label: String) {
            check(label, moves[name] == expected)
        }

        // Top petal: the arrows across it run along the ring, the arrows
        // through it run in and out.
        expect("haut→", .along(1),  "en haut, → va vers la pétale de droite")
        expect("haut←", .along(-1), "en haut, ← va vers celle de gauche")
        expect("haut↑", .outward,   "en haut, ↑ sort vers les réglages")
        expect("haut↓", .inward,    "en haut, ↓ rentre vers le cœur")

        // The bottom petal is the regression: with the old next/previous
        // mapping, → moved to the next index, which is to the *left* here.
        expect("bas→", .along(-1), "en bas, → va bien vers la droite de l'écran")
        expect("bas←", .along(1),  "en bas, ← va bien vers la gauche")
        expect("bas↓", .outward,   "en bas, ↓ sort vers les réglages")
        expect("bas↑", .inward,    "en bas, ↑ rentre vers le cœur")

        // On the sides the roles swap: up and down run along the ring.
        expect("droite↑", .along(-1), "à droite, ↑ remonte le long de l'anneau")
        expect("droite↓", .along(1),  "à droite, ↓ descend")
        expect("droite→", .outward,   "à droite, → sort")
        expect("droite←", .inward,    "à droite, ← rentre")
        expect("gauche↑", .along(1),  "à gauche, ↑ remonte aussi")
        expect("gauche↓", .along(-1), "à gauche, ↓ descend aussi")
        expect("gauche←", .outward,   "à gauche, ← sort")
        expect("gauche→", .inward,    "à gauche, → rentre")

        // A petal on the diagonal has every arrow at 45 degrees, so both
        // components are equal. Ties go outward, and the two arrows left over
        // still cover both ways round the ring.
        expect("diag↑", .outward,   "en diagonale, ↑ sort quand même")
        expect("diag→", .outward,   "et → aussi")
        expect("diag←", .along(-1), "← revient vers la pétale du haut")
        expect("diag↓", .along(1),  "↓ descend vers celle de droite")

        // The invariant that matters, and the one the first version broke:
        // whatever petal you are on, the settings band is reachable and both
        // ways round the ring are reachable. Checked on every petal of every
        // ring size the wheel can show, not just on the eight-petal case.
        let gaps = await MainActor.run { () -> [String] in
            let view = WheelView(frame: NSRect(x: 0, y: 0,
                                               width: WheelView.diameter,
                                               height: WheelView.diameter))
            let arrows: [DragMonitor.Key] = [.up, .down, .left, .right]
            var missing: [String] = []
            for count in 2...12 {
                view.petals = (0..<count).map {
                    Petal(label: "P\($0)", sub: nil, action: .copyPath)
                }
                for petal in 0..<count {
                    let angle = view.angle(ofPetal: petal)
                    let reached = arrows.compactMap {
                        WheelController.move(for: $0, atAngle: angle,
                                             inBand: false, in: view)
                    }
                    if !reached.contains(.outward) {
                        missing.append("\(count) pétales, n°\(petal) : aucun accès aux réglages")
                    }
                    if !reached.contains(.along(1)) || !reached.contains(.along(-1)) {
                        missing.append("\(count) pétales, n°\(petal) : l'anneau ne tourne pas des deux côtés")
                    }
                }
            }
            return missing
        }
        if gaps.isEmpty {
            check("de n'importe quelle pétale : réglages atteignables, anneau tournable des deux côtés", true)
        } else {
            for line in gaps.prefix(12) { say("  ! \(line)") }
            if gaps.count > 12 { say("  ! … et \(gaps.count - 12) autres") }
            check("de n'importe quelle pétale : réglages atteignables, anneau tournable des deux côtés", false)
        }

        // Same invariant inside an unfolded band, which is where it broke
        // second: a slot of the band almost never sits on an axis, so no arrow
        // was inward enough and the band could not be left at all. From every
        // slot, of every band size, on every petal, of every ring size.
        let trapped = await MainActor.run { () -> [String] in
            let view = WheelView(frame: NSRect(x: 0, y: 0,
                                               width: WheelView.diameter,
                                               height: WheelView.diameter))
            let arrows: [DragMonitor.Key] = [.up, .down, .left, .right]
            var stuck: [String] = []
            for count in 2...12 {
                view.petals = (0..<count).map {
                    Petal(label: "P\($0)", sub: nil, action: .copyPath)
                }
                for petal in 0..<count {
                    for slots in 1...5 {
                        for slot in 0..<slots {
                            let angle = view.angle(ofOption: slot, of: petal, count: slots)
                            let reached = arrows.compactMap {
                                WheelController.move(for: $0, atAngle: angle,
                                                     inBand: true, in: view)
                            }
                            let where_ = "\(count) pétales, n°\(petal), tuile \(slot + 1)/\(slots)"
                            if !reached.contains(.inward) {
                                stuck.append("\(where_) : on ne peut pas revenir")
                            }
                            if slots > 1 && (!reached.contains(.along(1))
                                             || !reached.contains(.along(-1))) {
                                stuck.append("\(where_) : la bande ne défile pas des deux côtés")
                            }
                            if reached.contains(.outward) {
                                stuck.append("\(where_) : une flèche sort encore plus loin")
                            }
                        }
                    }
                }
            }
            return stuck
        }
        if trapped.isEmpty {
            check("de n'importe quelle tuile des réglages : on revient toujours à l'anneau", true)
        } else {
            for line in trapped.prefix(12) { say("  ! \(line)") }
            if trapped.count > 12 { say("  ! … et \(trapped.count - 12) autres") }
            check("de n'importe quelle tuile des réglages : on revient toujours à l'anneau", false)
        }
    }

    /// La pastille du nombre de fichiers : le chiffre doit tomber au centre
    /// de la capsule. Mesuré sur les pixels, rendus quatre fois plus grands.
    @MainActor private static func badgeChecks() {
        for number in [1, 7, 42, 128] {
            let badge = CountBadge()
            badge.count = number
            let size = badge.intrinsicContentSize
            badge.frame = NSRect(origin: .zero, size: size)
            let zoom = 4
            let w = Int(size.width) * zoom, h = Int(size.height) * zoom
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                isPlanar: false, colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
                check("rendu de la pastille", false)
                return
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.scaleBy(x: CGFloat(zoom), y: CGFloat(zoom))
            badge.draw(badge.bounds)
            NSGraphicsContext.restoreGraphicsState()

            // Les pixels du chiffre : presque opaques, là où la capsule ne
            // l'est qu'à 16 %.
            var minX = w, maxX = 0, minY = h, maxY = 0
            for y in 0..<h {
                for x in 0..<w where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.6 {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            guard maxX >= minX else { check("le chiffre \(number) est dessiné", false); continue }
            let dx = abs(Double(minX + maxX) / 2 - Double(w - 1) / 2) / Double(zoom)
            let dy = (Double(minY + maxY) / 2 - Double(h - 1) / 2) / Double(zoom)
            check("pastille « \(number) » : centrée à \(round(dx * 10) / 10) × "
                  + "\(round(dy * 10) / 10) pt près", dx <= 0.6 && abs(dy) <= 0.5)
        }
    }

    /// La languette et la secousse : les réglages, et surtout ce qui compte
    /// comme une secousse -- un glisser qui hésite ne doit pas en être une.
    private static func shelfTabChecks() {
        UserDefaults.standard.removeObject(forKey: "shelfTabSide")
        UserDefaults.standard.removeObject(forKey: "shelfShake")
        check("la languette est à droite par défaut", ShelfStore.tabSide == .right)
        check("la secousse est active par défaut", ShelfStore.shakeToShelve)
        ShelfStore.tabSide = .left
        check("le côté se retient", ShelfStore.tabSide == .left)
        ShelfStore.shakeToShelve = false
        check("la secousse se coupe", !ShelfStore.shakeToShelve)

        // Une vraie secousse : 60 px d'aller-retour, toutes les 80 ms.
        var shake = ShakeDetector()
        var fired = 0
        var t: TimeInterval = 100
        for step in 0..<40 {
            let x = 500 + 60 * sin(Double(step) * .pi / 4)
            if shake.feed(x: x, at: t) { fired += 1 }
            t += 0.02
        }
        check("une secousse rapide est reconnue, une seule fois (\(fired))", fired == 1)

        // Le même mouvement, dix fois plus lent : quelqu'un qui cherche son
        // dossier, pas une secousse.
        shake.reset()
        fired = 0
        for step in 0..<40 {
            let x = 500 + 60 * sin(Double(step) * .pi / 4)
            if shake.feed(x: x, at: t) { fired += 1 }
            t += 0.2
        }
        check("un glisser lent qui va et vient n'est pas une secousse", fired == 0)

        // Rapide mais minuscule : la main qui tremble.
        shake.reset()
        fired = 0
        for step in 0..<40 {
            let x = 500 + 8 * sin(Double(step) * .pi / 2)
            if shake.feed(x: x, at: t) { fired += 1 }
            t += 0.02
        }
        check("un tremblement de quelques pixels n'est pas une secousse", fired == 0)

        // Un glisser droit vers le bord, sans retour.
        shake.reset()
        fired = 0
        for step in 0..<60 {
            if shake.feed(x: 100 + CGFloat(step) * 20, at: t) { fired += 1 }
            t += 0.016
        }
        check("un glisser droit n'est pas une secousse", fired == 0)

        // Les tailles de la languette : elle grandit pour un glisser, encore
        // pour la cible, et reste fine quand l'étagère est vide.
        let sizes = ShelfTabController.Mode.self
        check("la languette grandit pendant un glisser",
              sizes.dragging.size.width > sizes.resting.size.width
              && sizes.dragging.size.height > sizes.resting.size.height)
        check("et encore quand le fichier est dessus",
              sizes.targeted.size.width > sizes.dragging.size.width)
        check("vide, elle n'est qu'un trait",
              sizes.empty.size.width < sizes.resting.size.width)
    }

    /// The shelf, recipes, and a watched folder doing a real conversion.
    ///
    /// All three live in the user's own preferences, under the same bundle id
    /// as the app, so everything here is saved and put back.
    private static func shelfAndFolders(image: URL, in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let savedShelf = ShelfStore.paths
        let savedRecipes = Recipes.all
        let savedFolders = WatchedFolders.all
        let savedHandled = WatchedFolders.handled
        let savedLast = LastActions.stored
        let savedAutoOpen = ShelfStore.autoOpen
        let savedDragMoves = ShelfStore.dragMoves
        let savedSide = UserDefaults.standard.object(forKey: "shelfTabSide")
        let savedShake = UserDefaults.standard.object(forKey: "shelfShake")
        defer {
            UserDefaults.standard.set(savedSide, forKey: "shelfTabSide")
            UserDefaults.standard.set(savedShake, forKey: "shelfShake")
            ShelfStore.paths = savedShelf
            Recipes.all = savedRecipes
            WatchedFolders.all = savedFolders
            WatchedFolders.handled = savedHandled
            LastActions.stored = savedLast
            ShelfStore.autoOpen = savedAutoOpen
            ShelfStore.dragMoves = savedDragMoves
        }

        // --- Shelf --------------------------------------------------------
        ShelfStore.clear()
        check("l'étagère part vide", ShelfStore.count == 0)
        check("un fichier s'ajoute", ShelfStore.add([image]) == 1)
        check("le même ne s'ajoute pas deux fois", ShelfStore.add([image]) == 0)
        check("il y en a un", ShelfStore.count == 1)

        // The panel showing itself on drop is opt-in: a window appearing on
        // its own at the end of a gesture is in the way more often than not.
        // The real default, not one we just wrote: the key is removed first.
        UserDefaults.standard.removeObject(forKey: "shelfAutoOpen")
        check("« l'ouvrir au dépôt » est éteint par défaut", ShelfStore.autoOpen == false)
        ShelfStore.autoOpen = true
        check("le réglage se retient", ShelfStore.autoOpen == true)

        // Sortir un fichier : une seule opération dans le masque, sinon c'est
        // le dossier d'arrivée qui décide, et le réglage ne veut plus rien dire.
        check("sortir un fichier le déplace, par défaut", ShelfStore.dragMoves == true)
        check("et le masque ne propose que ça, vers Finder",
              ShelfStore.operation(intoFinder: true) == .move)
        // Codex, Slack, Mail, un navigateur : une pièce jointe, jamais un
        // déplacement. Avec .move seul, ils refusaient le dépôt.
        check("vers une autre app, une copie", ShelfStore.operation(intoFinder: false) == .copy)
        ShelfStore.dragMoves = false
        check("réglé sur copier, le masque suit", ShelfStore.operation(intoFinder: true) == .copy)
        check("et il ne propose pas aussi le déplacement",
              !ShelfStore.operation(intoFinder: true).contains(.move))
        ShelfStore.dragMoves = true

        shelfTabChecks()
        await MainActor.run { badgeChecks() }

        // La fenêtre d'aide ne doit jamais s'ouvrir pendant un autotest.
        let introSuppressed = await MainActor.run { HelpWindow.hasBeenSeen }
        check("l'autotest n'ouvre pas la fenêtre d'aide", introSuppressed)

        // 0.13.0 ouvrait une fenêtre d'aide vide : la vue de texte avait un
        // cadre nul, donc un conteneur de largeur nulle, donc aucun glyphe
        // posé. « Il y a du texte dans le modèle » ne l'aurait pas vu — il
        // faut mesurer ce qui est mis en page.
        let body = await MainActor.run { HelpWindow.body().length }
        check("la fenêtre d'aide a du texte (\(body) caractères)", body > 800)
        let m = await MainActor.run { HelpWindow.measure(width: 460) }
        check("il se met en page sur \(Int(m.height)) pt à 460 pt de large "
              + "(glyphes \(m.glyphs), conteneur \(Int(m.container)), stocké \(m.stored))",
              m.height > 400)
        let tall = m.height
        let narrow = await MainActor.run { HelpWindow.laidOutHeight(width: 380) }
        check(String(format: "plus étroit, il est plus haut (%.0f pt à 380 pt)", narrow),
              narrow > tall)

        // L'animation est un fichier copié par build.sh. Si la copie saute,
        // la fenêtre perd sa moitié haute sans rien dire : c'est le genre de
        // panne qu'un test de présence attrape et qu'une relecture rate.
        if let page = Bundle.main.url(forResource: "motion", withExtension: "html") {
            let html = (try? String(contentsOf: page, encoding: .utf8)) ?? ""
            check("l'animation est dans le bundle (\(html.count) caractères)",
                  html.count > 10_000)
            check("elle sait se mettre en mode embarqué",
                  html.contains("__myosotisEmbed") && html.contains("body.embed"))
            check("elle contient les cinq scènes",
                  html.components(separatedBy: "data-go=").count - 1 == 5)
        } else {
            // Un run hors bundle (swift run) n'a pas de ressources : on le dit
            // au lieu de faire croire à un échec.
            skips += 1
            say("  · animation : ignorée (pas de bundle)")
        }
        ShelfStore.autoOpen = false

        let ghost = root.appendingPathComponent("jamais-existé.png")
        check("un fichier inexistant est refusé", ShelfStore.add([ghost]) == 0)

        // A file that disappears behind our back must drop off the shelf
        // rather than sit there as a dead row.
        let doomed = root.appendingPathComponent("condamné.txt")
        try? "x".write(to: doomed, atomically: true, encoding: .utf8)
        check("un deuxième fichier s'ajoute", ShelfStore.add([doomed]) == 1)
        try? FileManager.default.removeItem(at: doomed)
        check("un fichier supprimé disparaît de l'étagère", ShelfStore.count == 1)
        check("mais son chemin est encore stocké", ShelfStore.paths.count == 2)

        ShelfStore.remove(image)
        check("retirer vide l'étagère", ShelfStore.count == 0)
        ShelfStore.clear()
        check("vider efface aussi les chemins morts", ShelfStore.paths.isEmpty)

        // --- Recipes ------------------------------------------------------
        Recipes.all = []
        let first = Ring.convert.petals(for: .image)[0]
        LastActions.stored = LastAction(ring: "convert", kind: "image",
                                        index: 0, option: nil, label: first.label)
        guard let recipe = Recipes.fromLastAction(named: "Mon JPG") else {
            check("une recette se fabrique depuis la dernière action", false)
            return
        }
        check("une recette se fabrique depuis la dernière action", true)
        check("elle garde le nom donné", recipe.name == "Mon JPG")
        check("elle se résout en une pétale", recipe.petal != nil)
        check("la pétale porte le nom de la recette", recipe.petal?.label == "Mon JPG")
        check("elle sait pour quel type de fichier", recipe.mediaKind == .image)

        var stale = recipe
        stale.label = "ÉTIQUETTE PÉRIMÉE"
        check("une recette périmée ne se résout pas", stale.petal == nil)
        var outOfRange = recipe
        outOfRange.index = 999
        check("un index hors anneau ne se résout pas", outOfRange.petal == nil)

        Recipes.add(recipe)
        check("elle est enregistrée", Recipes.all.count == 1)
        check("on la retrouve par son identifiant", Recipes.named(recipe.id) != nil)

        // --- The loop guard ----------------------------------------------
        // Deleting a recipe must take its folders with it, or a folder would
        // sit there watching and doing nothing.
        let orphan = WatchedFolder(path: root.path, recipeID: recipe.id)
        WatchedFolders.all = [orphan]
        Recipes.remove(recipe.id)
        check("supprimer une recette libère ses dossiers", WatchedFolders.all.isEmpty)
        Recipes.add(recipe)

        // --- A watched folder, converting for real ------------------------
        let watched = root.appendingPathComponent("surveillé")
        // Empty, every run. The test directory outlives a run, and a Converti/
        // already holding last run's results made the wait below end before
        // anything was converted -- then counted the new result as a loop.
        try? FileManager.default.removeItem(at: watched)
        try? FileManager.default.createDirectory(at: watched,
                                                 withIntermediateDirectories: true)
        WatchedFolders.all = [WatchedFolder(path: watched.path, recipeID: recipe.id)]
        WatchedFolders.handled = []

        let service = await MainActor.run { FolderService() }
        await MainActor.run { service.reload() }
        check("le dossier est bien surveillé",
              await MainActor.run { service.runningCount } == 1)

        // Drop a file in and wait for the result to appear in Converti/.
        let dropped = watched.appendingPathComponent("arrivée.png")
        try? FileManager.default.copyItem(at: image, to: dropped)

        let converted = watched.appendingPathComponent(convertedFolderName)
        // Results only: an image being written is a hidden temporary first.
        func results() -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(
                at: converted, includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles)) ?? [])
        }
        var produced: [URL] = []
        for _ in 0..<60 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            produced = results()
            if !produced.isEmpty, WatchedFolders.isHandled(dropped) { break }
        }
        check("un fichier déposé est converti", !produced.isEmpty)
        if let output = produced.first {
            check("le résultat est dans \(convertedFolderName)/",
                  output.deletingLastPathComponent().lastPathComponent == convertedFolderName)
            check("et pas à côté de la source",
                  !FileManager.default.fileExists(
                    atPath: watched.appendingPathComponent("arrivée.jpg").path))
        }
        check("l'original reste dans le dossier surveillé",
              FileManager.default.fileExists(atPath: dropped.path))
        check("il est marqué comme traité", WatchedFolders.isHandled(dropped))

        // The whole point of Converti/: the output must not be converted again.
        let before = produced.count
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let after = results().count
        check("le résultat n'est pas reconverti en boucle", after == before)

        await MainActor.run { service.stop() }
        check("les surveillances s'arrêtent",
              await MainActor.run { service.runningCount } == 0)
    }

    /// A small table with the cases that break naive converters: a comma and
    /// a quote inside a cell, a line break inside a cell, accents, a leading
    /// zero that must stay text.
    static func makeData(in root: URL) -> (URL, URL)? {
        let csv = root.appendingPathComponent("tableau.csv")
        let json = root.appendingPathComponent("liste.json")
        let table = "nom,ville,code,note\n"
            + "\"Dupont, Jean\",Orléans,045,12.5\n"
            + "\"Martin \"\"Jo\"\"\",Nîmes,30000,true\n"
            + "Léa,\"Saint-\nÉtienne\",42000,\n"
        let list = #"[{"id": 1, "nom": "Zoé", "tags": ["a", "b"]}, {"id": 2, "nom": "Paul", "ville": "Lyon"}]"#
        do {
            try table.write(to: csv, atomically: true, encoding: .utf8)
            try list.write(to: json, atomically: true, encoding: .utf8)
        } catch { return nil }
        return (csv, json)
    }

    private static func dataChecks(image: URL, in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        guard let (csv, json) = makeData(in: root) else {
            check("fixtures de données", false); return
        }
        check("un .csv est une donnée", MediaKind.of(csv) == .data)
        check("un .json est une donnée", MediaKind.of(json) == .data)
        check("un .tsv aussi", MediaKind.of(URL(fileURLWithPath: "/x/a.tsv")) == .data)

        // The parser, on the cases that matter.
        let rows = CSV.parse((try? String(contentsOf: csv, encoding: .utf8)) ?? "", separator: ",")
        check("CSV : 4 lignes, guillemets et retour à la ligne compris", rows.count == 4)
        check("CSV : virgule dans une cellule", rows.count > 1 && rows[1][0] == "Dupont, Jean")
        check("CSV : guillemets doublés", rows.count > 2 && rows[2][0] == "Martin \"Jo\"")
        check("CSV : retour à la ligne dans une cellule",
              rows.count > 3 && rows[3][1] == "Saint-\nÉtienne")
        check("CSV : cellule vide en fin de ligne", rows.count > 3 && rows[3].count == 4)
        check("séparateur ; deviné", CSV.guessSeparator("a;b;c\n1;2;3") == ";")
        check("séparateur tabulation deviné", CSV.guessSeparator("a\tb\n1\t2") == "\t")
        check("une virgule entre guillemets ne compte pas",
              CSV.guessSeparator("\"a,b,c\";d\n") == ";")
        check("CSV sans retour final", CSV.parse("a,b\n1,2", separator: ",").count == 2)
        check("CSV en CRLF", CSV.parse("a,b\r\n1,2\r\n", separator: ",") == [["a", "b"], ["1", "2"]])

        // Types: only what survives the round trip.
        check("045 reste du texte", DataJobs.typed("045") == .string("045"))
        check("12.5 devient un nombre", DataJobs.typed("12.5") == .number("12.5"))
        check("true devient un booléen", DataJobs.typed("true") == .bool(true))
        check("un identifiant à 20 chiffres reste du texte",
              DataJobs.typed("12345678901234567890") == .string("12345678901234567890"))
        check("1e3 reste du texte", DataJobs.typed("1e3") == .string("1e3"))

        // The JSON parser keeps key order and refuses what is not JSON.
        let parsed = try? JSONParser.parse(#"{"z": 1, "a": [true, null, "é\u00e9\ud83d\ude00"], "m": -0.5e2}"#)
        if case let .object(pairs)? = parsed {
            check("JSON : ordre des clés gardé", pairs.map(\.0) == ["z", "a", "m"])
            check("JSON : échappements et paires de substitution",
                  pairs[1].1 == .array([.bool(true), .null, .string("éé😀")]))
            check("JSON : nombre gardé tel qu'écrit", pairs[2].1 == .number("-0.5e2"))
        } else {
            check("JSON valide lu", false)
        }
        for bad in ["{\"a\": 1,}", "[1 2]", "{'a': 1}", "\"x\ny\"", "01", "[1] x"] {
            check("JSON invalide refusé : \(bad.replacingOccurrences(of: "\n", with: "⏎"))",
                  (try? JSONParser.parse(bad)) == nil)
        }
        let deep = String(repeating: "[", count: 5_000) + String(repeating: "]", count: 5_000)
        check("JSON imbriqué 5 000 fois refusé sans planter", (try? JSONParser.parse(deep)) == nil)

        // CSV → JSON → CSV gives the same table back.
        let toJSON = root.appendingPathComponent("aller.json")
        guard case .success = DataJobs.convert(csv, to: .json(indent: true), output: toJSON),
              let text = try? String(contentsOf: toJSON, encoding: .utf8) else {
            check("CSV → JSON", false); return
        }
        check("CSV → JSON : JSON valide pour le système aussi",
              (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil)
        check("CSV → JSON : le code postal garde son zéro", text.contains(#""code": "045""#))
        check("CSV → JSON : la note est un nombre", text.contains(#""note": 12.5"#))
        let back = root.appendingPathComponent("retour.csv")
        guard case .success = DataJobs.convert(toJSON, to: .csv(separator: ",", excel: false),
                                               output: back),
              let again = try? String(contentsOf: back, encoding: .utf8) else {
            check("JSON → CSV", false); return
        }
        check("CSV → JSON → CSV : même tableau",
              CSV.parse(again, separator: ",") == rows)

        // JSON with uneven objects: the columns are the union, in order.
        let table = root.appendingPathComponent("liste.csv")
        if case .success = DataJobs.convert(json, to: .csv(separator: ",", excel: false),
                                            output: table),
           let out = try? String(contentsOf: table, encoding: .utf8) {
            let lines = CSV.parse(out, separator: ",")
            check("JSON → CSV : colonnes réunies dans l'ordre",
                  lines.first == ["id", "nom", "tags", "ville"])
            check("JSON → CSV : un tableau imbriqué reste en JSON dans sa cellule",
                  lines.count > 1 && lines[1][2] == #"["a","b"]"#)
            check("JSON → CSV : une clé absente donne une cellule vide",
                  lines.count > 1 && lines[1][3] == "")
        } else {
            check("JSON → CSV", false)
        }

        // Excel's dialect: BOM, semicolons, CRLF.
        let excel = root.appendingPathComponent("excel.csv")
        if case .success = DataJobs.convert(csv, to: .csv(separator: ";", excel: true),
                                            output: excel),
           let bytes = try? Data(contentsOf: excel) {
            check("Excel : BOM UTF-8 en tête", bytes.starts(with: [0xEF, 0xBB, 0xBF]))
            let out = String(decoding: bytes.dropFirst(3), as: UTF8.self)
            check("Excel : points-virgules et CRLF", out.hasPrefix("nom;ville;code;note\r\n"))
        } else {
            check("CSV pour Excel", false)
        }

        // A CSV saved by a French Excel: Windows-1252, semicolons.
        let legacy = root.appendingPathComponent("ancien.csv")
        try? "nom;ville\nÉlise;Besançon\n".data(using: .windowsCP1252)?.write(to: legacy)
        let fromLegacy = root.appendingPathComponent("ancien.json")
        if case .success = DataJobs.convert(legacy, to: .json(indent: false), output: fromLegacy),
           let out = try? String(contentsOf: fromLegacy, encoding: .utf8) {
            check("CSV Windows-1252 lu, accents compris",
                  out == #"[{"nom":"Élise","ville":"Besançon"}]"# + "\n")
        } else {
            check("CSV Windows-1252", false)
        }

        // What cannot be a table says so.
        let scalar = root.appendingPathComponent("nombre.json")
        try? "42".write(to: scalar, atomically: true, encoding: .utf8)
        check("un JSON qui n'est pas une liste : refusé, avec la raison",
              DataJobs.convert(scalar, to: .csv(separator: ",", excel: false),
                               output: root.appendingPathComponent("x.csv")) == .failure(.notTabular))
        let broken = root.appendingPathComponent("casse.json")
        try? "{\n  \"a\": 1,\n  \"b\" 2\n}".write(to: broken, atomically: true, encoding: .utf8)
        check("un JSON cassé dit où",
              DataJobs.convert(broken, to: .json(indent: true),
                               output: root.appendingPathComponent("y.json"))
                == .failure(.badJSON(L("line %d, column %d", 3, 7))))

        // Data URI.
        if let uri = DataJobs.dataURI(image, style: .bare),
           let comma = uri.firstIndex(of: ",") {
            check("data URI : type MIME de l'image", uri.hasPrefix("data:image/png;base64,"))
            let decoded = Data(base64Encoded: String(uri[uri.index(after: comma)...]))
            check("data URI : le base64 redonne le fichier", decoded == (try? Data(contentsOf: image)))
        } else {
            check("data URI", false)
        }
        check("data URI CSS", DataJobs.dataURI(image, style: .css)?.hasPrefix("url(\"data:") == true)
        check("data URI <img>", DataJobs.dataURI(image, style: .img)?.hasPrefix("<img src=\"data:") == true)
        check("data URI d'un SVG : image/svg+xml",
              DataJobs.mimeType(for: URL(fileURLWithPath: "/x/a.svg")) == "image/svg+xml")
    }

    /// Text to speech, written to a file and then measured: it must last a
    /// believable time for the sentence it says.
    private static func voiceChecks(documents: [URL], pdfs: [URL], in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        check("langue détectée : français",
              VoiceJobs.detectLanguage("Bonjour, ceci est une phrase écrite en français.") == "fr")
        check("langue détectée : anglais",
              VoiceJobs.detectLanguage("Hello, this is a sentence written in English.") == "en")
        let long = String(repeating: "Une phrase assez courte. ", count: 400)
        let chunks = VoiceJobs.chunked(long + "\n\nFin.")
        check("un long texte est découpé", chunks.count > 1)
        check("rien n'est perdu au découpage",
              chunks.joined().filter { !$0.isWhitespace }
                == (long + "Fin.").filter { !$0.isWhitespace })

        guard VoiceJobs.canSpeak("fr") || VoiceJobs.canSpeak("en") else {
            skips += 1
            say("  · lecture à voix haute : ignorée (aucune voix sur cette machine)")
            return
        }
        let language = VoiceJobs.canSpeak("fr") ? "fr" : "en"
        let sentence = language == "fr"
            ? "Bonjour. Ceci est un test de lecture à voix haute. Myosotis écrit le son à côté du fichier."
            : "Hello. This is a read aloud test. Myosotis writes the sound next to the file."
        let source = root.appendingPathComponent("phrase.txt")
        try? sentence.write(to: source, atomically: true, encoding: .utf8)

        let target = root.appendingPathComponent("phrase.m4a")
        let started = Date()
        let result = await VoiceJobs.speak(source, localeID: nil, to: target, report: { _ in })
        let elapsed = Date().timeIntervalSince(started)
        guard case let .success(spoken) = result else {
            if case let .failure(reason) = result { check("lecture : \(reason.message)", false) }
            return
        }
        say("  voix : \(spoken.voice)\(spoken.basic ? " (basique)" : "") · "
            + String(format: "%.1f s", elapsed))
        if let file = try? AVAudioFile(forReading: spoken.url) {
            let seconds = Double(file.length) / file.fileFormat.sampleRate
            check(String(format: "M4A lisible, %.1f s de parole", seconds), seconds > 2 && seconds < 30)
        } else {
            check("M4A lisible", false)
        }

        // Every document fixture and a PDF, through the petal itself.
        for url in documents + pdfs.prefix(1) {
            let petal = Petal(label: "Lire", sub: nil, action: .speak(locale: nil))
            let outcome = await Converter.execute(petal, on: [url], report: { _ in })
            check("lecture de \(url.lastPathComponent) : \(outcome.message)",
                  outcome.done == 1 && outcome.failed == 0)
        }

        // Nothing to say: said, not an empty file.
        let blank = root.appendingPathComponent("vide.txt")
        try? "   \n\n".write(to: blank, atomically: true, encoding: .utf8)
        let silent = root.appendingPathComponent("vide.m4a")
        check("un fichier sans texte est refusé",
              await VoiceJobs.speak(blank, localeID: nil, to: silent, report: { _ in })
                == .failure(.noText))
        check("… et rien n'est écrit", !FileManager.default.fileExists(atPath: silent.path))
    }

    /// Speech to text. The fixture is spoken by `say`, so the check is
    /// end-to-end: synthesised voice in, real transcript out.
    private static func speechChecks(in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // The timecode format is pure arithmetic, so it is checked whatever the
        // permission situation.
        check("00:00:00,000 au départ", SpeechJobs.stamp(0) == "00:00:00,000")
        check("1,5 s → 00:00:01,500", SpeechJobs.stamp(1.5) == "00:00:01,500")
        check("3725,25 s → 01:02:05,250", SpeechJobs.stamp(3725.25) == "01:02:05,250")
        check("un temps négatif ne casse rien", SpeechJobs.stamp(-4) == "00:00:00,000")

        guard SpeechJobs.canTranscribe("fr-FR") || SpeechJobs.canTranscribe("en-US") else {
            skips += 1
            say("  · transcription : ignorée (aucune langue hors-ligne sur cette machine)")
            return
        }
        check("le hors-ligne est disponible pour au moins une langue", true)

        // No prompt from a test run: an unattended --selftest must not stop on
        // a system dialog. Until the permission is granted by using the wheel
        // once, this part is skipped and says so.
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            skips += 1
            say("  · transcription réelle : ignorée (autorisation pas encore accordée — "
                + "utilise la roue une fois sur un fichier audio)")
            return
        }

        let language = SpeechJobs.canTranscribe("fr-FR") ? "fr-FR" : "en-US"
        let sentence = language == "fr-FR"
            ? "Bonjour. Ceci est un test de transcription. Myosotis écrit le texte à côté du fichier."
            : "Hello. This is a transcription test. Myosotis writes the text next to the file."
        guard let spoken = makeSpeech(sentence, in: root) else {
            check("fixture parlée fabriquée par say", false)
            return
        }
        check("fixture parlée fabriquée par say", true)

        switch await SpeechJobs.transcribe(spoken, localeID: language, srt: false,
                                           to: root.appendingPathComponent("t.txt"),
                                           report: { _ in }) {
        case let .success(written):
            let text = (try? String(contentsOf: written, encoding: .utf8)) ?? ""
            check("le texte n'est pas vide", !text.isEmpty)
            // One distinctive word is enough: asking for the sentence word for
            // word would be testing the recogniser, not Myosotis.
            let needle = language == "fr-FR" ? "transcription" : "transcription"
            check("le mot « \(needle) » est reconnu",
                  text.lowercased().contains(needle))
        case let .failure(reason):
            check("transcription en texte (\(reason.message))", false)
        }

        switch await SpeechJobs.transcribe(spoken, localeID: language, srt: true,
                                           to: root.appendingPathComponent("t.srt"),
                                           report: { _ in }) {
        case let .success(written):
            let srt = (try? String(contentsOf: written, encoding: .utf8)) ?? ""
            let lines = srt.split(separator: "\n", omittingEmptySubsequences: false)
                .map(String.init)
            check("le SRT commence par le numéro 1", lines.first == "1")
            check("il a une ligne de temps avec -->",
                  lines.contains { $0.contains(" --> ") })
            // SRT wants a comma for the milliseconds. A dot is the classic bug.
            if let timing = lines.first(where: { $0.contains(" --> ") }) {
                check("les millisecondes sont après une virgule", timing.contains(","))
                check("pas de point dans le timecode",
                      !timing.replacingOccurrences(of: " --> ", with: "").contains("."))
            } else {
                check("ligne de temps trouvée", false)
            }
            check("chaque cue est séparée par une ligne vide", srt.contains("\n\n"))
        case let .failure(reason):
            check("transcription en SRT (\(reason.message))", false)
        }

        // And from a video, which has to go through the audio export first.
        if let movie = await wrapInMovie(spoken, in: root) {
            switch await SpeechJobs.transcribe(movie, localeID: language, srt: false,
                                               to: root.appendingPathComponent("v.txt"),
                                               report: { _ in }) {
            case .success(let written):
                let text = (try? String(contentsOf: written, encoding: .utf8)) ?? ""
                check("une vidéo se transcrit aussi", !text.isEmpty)
            case let .failure(reason):
                check("transcription d'une vidéo (\(reason.message))", false)
            }
        } else {
            check("fixture vidéo parlée", false)
        }
    }

    /// `say` writes an AIFF. It is a synthesised voice, which is exactly what
    /// makes it a usable fixture: same words every run, no recording to ship.
    private static func makeSpeech(_ text: String, in directory: URL) -> URL? {
        let target = directory.appendingPathComponent("parle.aiff")
        try? FileManager.default.removeItem(at: target)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-o", target.path, text]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              FileManager.default.fileExists(atPath: target.path) else { return nil }
        return target
    }

    /// The spoken audio muxed onto a silent clip, so the video path -- which
    /// exports the audio out before transcribing -- gets exercised too.
    private static func wrapInMovie(_ audio: URL, in directory: URL) async -> URL? {
        guard let silent = await makeSilentVideo(in: directory) else { return nil }
        return await mux(video: silent, audio: audio, in: directory)
    }

    /// Two files with known contents, zipped: enough to list and to unpack.
    private static func makeArchive(in directory: URL) -> URL? {
        let folder = directory.appendingPathComponent("archive-src")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? "premier".write(to: folder.appendingPathComponent("un.txt"),
                                    atomically: true, encoding: .utf8)) != nil,
              (try? "second".write(to: folder.appendingPathComponent("deux.txt"),
                                   atomically: true, encoding: .utf8)) != nil
        else { return nil }

        let target = directory.appendingPathComponent("fixture.zip")
        try? FileManager.default.removeItem(at: target)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = folder
        process.arguments = ["-q", "-X", target.path, "un.txt", "deux.txt"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return target
    }

    private static func imageCount(_ url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return 0 }
        return CGImageSourceGetCount(source)
    }

    private static func largestWidth(_ url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return 0 }
        var widest = 0
        for index in 0..<CGImageSourceGetCount(source) {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil)
                    as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int else { continue }
            widest = max(widest, width)
        }
        return widest
    }

    private static func gifLoopCount(_ url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
              let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        else { return nil }
        return gif[kCGImagePropertyGIFLoopCount] as? Int
    }

    private static func gifDelay(_ url: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        else { return nil }
        return gif[kCGImagePropertyGIFDelayTime] as? Double
    }

    /// Contents and existence in one value. nil means the file is gone.
    private static func fingerprint(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Output verification
    //
    // "a file came out" is not proof that a setting did anything. These run a
    // single petal into a clean folder and measure the result.

    private static func verify(image: URL, tone: URL, in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        if let big = await alone(jpegAction(0.95), on: image, named: "jpg-95", in: root, ext: "jpg"),
           let small = await alone(jpegAction(0.40), on: image, named: "jpg-40", in: root, ext: "jpg") {
            check("JPG q 95 (\(size(big)) o) plus gros que q 40 (\(size(small)) o)",
                  size(big) > size(small))
        } else {
            check("JPG : les deux qualités sortent", false)
        }

        if let resized = await alone(
            .image(type: .jpeg, quality: 0.9, maxWidth: 720, stripMetadata: false),
            on: image, named: "jpg-720", in: root, ext: "jpg") {
            check("option 720 px donne \(pixelWidth(resized) ?? -1) px", pixelWidth(resized) == 720)
        } else {
            check("option de largeur sort un fichier", false)
        }

        if let high = await alone(.audioNative(format: .m4a, bitrate: 256_000),
                                  on: tone, named: "m4a-256", in: root, ext: "m4a"),
           let low = await alone(.audioNative(format: .m4a, bitrate: 64_000),
                                 on: tone, named: "m4a-64", in: root, ext: "m4a") {
            let ratio = Double(size(high)) / Double(max(size(low), 1))
            check(String(format: "M4A 256k / 64k = %.1fx (%d o vs %d o)",
                         ratio, size(high), size(low)), ratio > 1.5)
        } else {
            check("M4A : les deux débits sortent", false)
        }

        // Le débit d'un pétale n'est qu'une demande. AAC refuse 256k sur du
        // 22 050 Hz mono, et AVAudioFile répond en refusant de s'ouvrir : la
        // conversion d'un mémo vocal en M4A échouait d'un bloc.
        check("AAC : 256k demandé sur 22 050 Hz mono rendu à 64k",
              AVJobs.aacBitrate(256_000, sampleRate: 22_050, channels: 1) == 64_000)
        check("AAC : 256k demandé sur 44 100 Hz stéréo laissé tel quel",
              AVJobs.aacBitrate(256_000, sampleRate: 44_100, channels: 2) == 256_000)
        check("AAC : 48k demandé sur 22 050 Hz mono laissé tel quel",
              AVJobs.aacBitrate(48_000, sampleRate: 22_050, channels: 1) == 48_000)
        check("AAC : un taux d'échantillonnage nul ne fait pas boucler",
              AVJobs.aacBitrate(256_000, sampleRate: 0, channels: 1) == 256_000)

        if let voice = makeVoiceTone(in: root) {
            if let m4a = await alone(.audioNative(format: .m4a, bitrate: 256_000),
                                     on: voice, named: "m4a-voix", in: root, ext: "m4a") {
                check("M4A sort bien d'une voix en 22 050 Hz mono (\(size(m4a)) o)",
                      size(m4a) > 1_024)
                // Un M4A dont l'atome moov manque fait quand même sa taille :
                // il faut le réouvrir pour savoir s'il vaut quelque chose.
                if let read = try? AVAudioFile(forReading: m4a) {
                    let seconds = Double(read.length) / read.fileFormat.sampleRate
                    check(String(format: "il se relit et dure %.1f s (2 s attendues)", seconds),
                          seconds > 1.8 && seconds < 2.4)
                } else {
                    check("le M4A produit se relit", false)
                }
                let estimate = await SizeEstimator.estimate(
                    .audioNative(format: .m4a, bitrate: 256_000), urls: [voice])
                if let bytes = estimate?.bytes {
                    // 2 s à 64 kbps ≈ 16 ko. Une estimation à 256k en annoncerait
                    // 64 ko, soit quatre fois le fichier réellement écrit.
                    let ratio = Double(bytes) / Double(max(size(m4a), 1))
                    check(String(format: "l'estimation suit le débit réel (%.1fx)", ratio),
                          ratio > 0.5 && ratio < 2.0)
                } else {
                    check("une estimation sort pour la voix en M4A", false)
                }
            } else {
                check("M4A sort bien d'une voix en 22 050 Hz mono", false)
            }
        } else {
            check("fixture voix 22 050 Hz mono fabriquée", false)
        }

        if let deep = await aloneSequence(.sequenceStills(type: .png, deep: true),
                                          named: "png-16", in: root, ext: "png"),
           let flat = await aloneSequence(.sequenceStills(type: .png, deep: false),
                                          named: "png-8", in: root, ext: "png") {
            check("PNG 16 annoncé, \(depth(deep) ?? -1) bits obtenus", depth(deep) == 16)
            check("PNG 8 annoncé, \(depth(flat) ?? -1) bits obtenus", depth(flat) == 8)
        } else {
            check("PNG : les deux profondeurs sortent", false)
        }
    }

    /// Converting must not touch the clipboard. Only three actions may: copy
    /// the path, copy the file, list an archive. Worth measuring rather than
    /// reading, because a clipboard manager showing a preview after every
    /// conversion is exactly what a stray write would look like from outside.
    private static func clipboardChecks(_ image: URL, in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let before = await MainActor.run { NSPasteboard.general.changeCount }
        _ = await alone(jpegAction(0.9), on: image, named: "jpeg", in: root, ext: "jpg")
        let afterConvert = await MainActor.run { NSPasteboard.general.changeCount }
        check("convertir ne touche pas le presse-papier", afterConvert == before)

        // The same instrument, on an action that must change it. Without this,
        // the check above would also pass if changeCount never moved at all.
        let folder = root.appendingPathComponent("copie")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(image.lastPathComponent)
        try? FileManager.default.copyItem(at: image, to: copy)
        _ = await Converter.execute(Petal(label: "copie", sub: nil, action: .copyFile),
                                    on: [copy], report: { _ in })
        let afterCopy = await MainActor.run { NSPasteboard.general.changeCount }
        check("« copier le fichier » le touche bien", afterCopy > afterConvert)
    }

    private static func jpegAction(_ quality: Double) -> PetalAction {
        .image(type: .jpeg, quality: quality, maxWidth: nil, stripMetadata: false)
    }

    /// One petal, one input, in a folder of its own, so the output name is known.
    private static func alone(_ action: PetalAction,
                              on fixture: URL,
                              named: String,
                              in root: URL,
                              ext: String) async -> URL? {
        let folder = root.appendingPathComponent(named)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(fixture.lastPathComponent)
        try? FileManager.default.copyItem(at: fixture, to: copy)

        let outcome = await Converter.execute(Petal(label: named, sub: nil, action: action),
                                              on: [copy], report: { _ in })
        guard outcome.done > 0 else { return nil }
        return produced(in: folder, ext: ext, excluding: copy)
    }

    private static func aloneSequence(_ action: PetalAction,
                                      named: String,
                                      in root: URL,
                                      ext: String) async -> URL? {
        let folder = root.appendingPathComponent(named)
        try? FileManager.default.removeItem(at: folder)
        guard let first = makeSequence(in: root, named: named) else { return nil }
        let outcome = await Converter.execute(Petal(label: named, sub: nil, action: action),
                                              on: [first], report: { _ in })
        guard outcome.done > 0 else { return nil }
        return produced(in: folder, ext: ext, excluding: nil)
    }

    private static func produced(in folder: URL, ext: String, excluding: URL?) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first {
            $0.pathExtension.lowercased() == ext
                && $0.lastPathComponent != excluding?.lastPathComponent
        }
    }

    private static func size(_ url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? Int) ?? 0
    }

    private static func imageProperty(_ url: URL, _ key: CFString) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any] else { return nil }
        return properties[key] as? Int
    }

    private static func depth(_ url: URL) -> Int? {
        imageProperty(url, kCGImagePropertyDepth)
    }

    private static func pixelWidth(_ url: URL) -> Int? {
        imageProperty(url, kCGImagePropertyPixelWidth)
    }

    // MARK: - Estimate accuracy
    //
    // The wheel promises a size before the mouse is released. These run the
    // estimate and the real conversion on the same file and compare them.
    // "exact" must match to the byte; "≈" must land inside its tolerance;
    // "≤" must never come out under the real file.

    private static func accuracy(image: URL, clip: URL, tone: URL, in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        await compare("JPG q 90", jpegAction(0.90), on: image, in: root, ext: "jpg")
        await compare("PNG", .image(type: .png, quality: 1.0, maxWidth: nil, stripMetadata: false),
                      on: image, in: root, ext: "png")
        if Converter.canWrite(.heic) {
            await compare("HEIC q 85",
                          .image(type: .heic, quality: 0.85, maxWidth: nil, stripMetadata: false),
                          on: image, in: root, ext: "heic")
        }
        await compare("MP4 H.264",
                      .avPreset(name: AVAssetExportPresetHighestQuality, container: .mp4),
                      on: clip, in: root, ext: "mp4", tolerance: 0.60)
        await compare("Sans audio", .avStripAudio, on: clip, in: root, ext: "mp4",
                      tolerance: 0.30)
        await compare("WAV 24 bits", .audioNative(format: .wav, bitrate: 0),
                      on: tone, in: root, ext: "wav", tolerance: 0.02)
        await compare("M4A 256k", .audioNative(format: .m4a, bitrate: 256_000),
                      on: tone, in: root, ext: "m4a", tolerance: 0.20)
        await compare("ZIP", .zip, on: image, in: root, ext: "zip")
        await compareSequence("Séquence PNG 16", .sequenceStills(type: .png, deep: true),
                              in: root, tolerance: 0.05)

        // A 17,7 Mpx image: cheap formats must still be exact, and the one that
        // blows the time budget must show nothing rather than guess.
        if let large = makeLargeImage(in: root) {
            await compare("JPG 17,7 Mpx", jpegAction(0.90), on: large, in: root, ext: "jpg")
            await compare("HEIC 17,7 Mpx",
                          .image(type: .heic, quality: 0.85, maxWidth: nil, stripMetadata: false),
                          on: large, in: root, ext: "heic")
            // AVIF only. The estimator returns nil both when a format cannot be
            // written at all and when the image blows the time budget, so on a
            // machine without an AVIF encoder the first of these two checks
            // would pass for the wrong reason and the second would fail. Which
            // is exactly what the first public CI run showed: the runner has no
            // AVIF encoder, and the pair said "hors budget" about a format it
            // simply does not have.
            if Converter.canWrite(.avif) {
                let avif = await SizeEstimator.estimate(
                    .image(type: .avif, quality: 0.80, maxWidth: nil, stripMetadata: false),
                    urls: [large])
                check("AVIF 17,7 Mpx : hors budget, aucun chiffre annoncé", avif == nil)
                // But a width option brings it back inside the budget.
                let small = await SizeEstimator.estimate(
                    .image(type: .avif, quality: 0.80, maxWidth: 1080, stripMetadata: false),
                    urls: [large])
                check("AVIF réduit à 1080 px : chiffre annoncé", small != nil)
            } else {
                skips += 2
                say("  — budget AVIF : ignoré (cette machine n'écrit pas l'AVIF)")
            }
            // Le même couple, sur un format que toute machine sait écrire :
            // ce qui est mesuré ici c'est le budget, et il doit être mesuré
            // partout, pas seulement là où l'AVIF existe.
            let heavy = await SizeEstimator.estimate(
                .image(type: .png, quality: 1, maxWidth: nil, stripMetadata: false),
                urls: [large])
            check("PNG 17,7 Mpx : dans le budget, chiffre annoncé", heavy != nil)
        } else {
            check("fixture large : fabriquée", false)
        }
    }

    private static func compare(_ name: String,
                                _ action: PetalAction,
                                on fixture: URL,
                                in root: URL,
                                ext: String,
                                tolerance: Double = 0) async {
        let folder = root.appendingPathComponent(slug(name))
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(fixture.lastPathComponent)
        try? FileManager.default.copyItem(at: fixture, to: copy)

        guard let estimate = await SizeEstimator.estimate(action, urls: [copy]) else {
            check("\(name) : aucune estimation produite", false)
            return
        }
        let outcome = await Converter.execute(Petal(label: name, sub: nil, action: action),
                                               on: [copy], report: { _ in })
        guard outcome.done > 0,
              let produced = produced(in: folder, ext: ext, excluding: copy) else {
            check("\(name) : aucune sortie produite", false)
            return
        }
        report(name, estimate: estimate, real: size(produced), tolerance: tolerance)
    }

    private static func compareSequence(_ name: String,
                                        _ action: PetalAction,
                                        in root: URL,
                                        tolerance: Double) async {
        let folder = root.appendingPathComponent(slug(name))
        try? FileManager.default.removeItem(at: folder)
        guard let first = makeSequence(in: root, named: slug(name)) else {
            check("\(name) : fixture absente", false)
            return
        }
        guard let estimate = await SizeEstimator.estimate(action, urls: [first]) else {
            check("\(name) : aucune estimation produite", false)
            return
        }
        let outcome = await Converter.execute(Petal(label: name, sub: nil, action: action),
                                               on: [first], report: { _ in })
        guard outcome.done > 0 else {
            check("\(name) : aucune sortie produite", false)
            return
        }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        let real = files.filter { $0.pathExtension.lowercased() == "png" }
            .reduce(0) { $0 + size($1) }
        report(name, estimate: estimate, real: real, tolerance: tolerance)
    }

    private static func report(_ name: String,
                               estimate: (bytes: Int, confidence: SizeEstimator.Confidence),
                               real: Int,
                               tolerance: Double) {
        let drift = abs(Double(estimate.bytes - real)) / Double(max(real, 1))
        let ok: Bool
        switch estimate.confidence {
        case .exact:       ok = estimate.bytes == real
        case .approximate: ok = drift <= tolerance
        case .atMost:      ok = estimate.bytes >= real
        }
        let detail = String(format: "%@ [%@] estimé %d o, réel %d o, écart %.1f %%",
                            name, estimate.confidence.mark, estimate.bytes, real, drift * 100)
        check(detail, ok)
    }

    private static func slug(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "é", with: "e")
    }

    // MARK: - Wheel geometry

    private static func geometry(in root: URL) {
        let size = WheelView.diameter
        let view = WheelView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.petals = Ring.convert.petals(for: .image)   // JPG carries 3 options
        let c = size / 2

        // Aimed at the live metrics, not at hard-coded radii: the wheel is meant
        // to be retunable without rewriting its tests.
        let m = view.metrics
        let onPetal = Double(m.inner + m.outer) / 2
        let onOption = Double(m.optionInner + m.optionOuter) / 2
        let stepDegrees = 360.0 / Double(view.petals.count)

        func at(_ degrees: Double, _ radius: Double) -> CGPoint {
            let a = degrees * .pi / 180
            return CGPoint(x: c + cos(a) * radius, y: c + sin(a) * radius)
        }

        check("7 pétales dans l'anneau image", view.petals.count == 7)
        check("centre = annulation", view.hit(at: CGPoint(x: c, y: c)) == .none)
        check("haut = pétale 0", view.hit(at: at(90, onPetal)) == .petal(0))
        check("sens horaire : pétale 1",
              view.hit(at: at(90 - stepDegrees, onPetal)) == .petal(1))
        check("pétale 2", view.hit(at: at(90 - 2 * stepDegrees, onPetal)) == .petal(2))
        check("très loin = annulation",
              view.hit(at: at(90, Double(m.optionOuter) + 90)) == .none)
        check("anneau fermé : rien dans la bande des réglages",
              view.hit(at: at(90, onOption)) == .none)

        view.expanded = 0
        check("anneau ouvert, milieu = option 1", view.hit(at: at(90, onOption)) == .option(1))
        check("anneau ouvert, gauche = option 0",
              view.hit(at: at(90 + stepDegrees / 3, onOption)) == .option(0))
        check("anneau ouvert, droite = option 2",
              view.hit(at: at(90 - stepDegrees / 3, onOption)) == .option(2))
        check("anneau ouvert, pétale 0 reste cliquable",
              view.hit(at: at(90, onPetal)) == .petal(0))
        check("anneau d'un autre pétale inactif",
              view.hit(at: at(90 - stepDegrees, onOption)) == .none)

        // PNG, the second petal, has no settings to open.
        check("pétale sans option", view.petals[1].options.isEmpty)

        // Every option's text, and the line that explains it, fits its tile.
        // The drawing cuts what does not fit in the middle: "Taille…gine" is
        // not a label, and nothing else would catch it.
        let kinds: [MediaKind] = [.image, .video, .audio, .sequence, .document,
                                  .vector, .web, .pdf, .data, .raw, .archive]
        let labelFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        let subFont = NSFont.systemFont(ofSize: 10, weight: .regular)
        var cut: [String] = []
        for ring in [Ring.convert, .tools, .actions] {
            for kind in kinds {
                let petals = ring.petals(for: kind)
                for petal in petals where !petal.options.isEmpty {
                    let room = WheelView.optionTextWidth(petals: petals.count,
                                                         options: petal.options.count)
                    for option in petal.options {
                        let texts = [(option.label, labelFont)]
                            + (option.sub.map { [($0, subFont)] } ?? [])
                        for (text, font) in texts
                        where (text as NSString).size(withAttributes: [.font: font]).width > room {
                            cut.append("\(kind.rawValue) \(petal.label) « \(text) »")
                        }
                    }
                }
            }
        }
        check("chaque option tient dans sa case" + (cut.isEmpty ? "" : " : " + cut.joined(separator: ", ")),
              cut.isEmpty)

        // The rule the petals are built on: the channel between two neighbours is
        // a constant width, not a constant angle. Measured at the hub and at the
        // rim, it has to be the same number -- the old constant-angle version
        // went from 2,9 pt to 5,9 pt here, which is the bug this replaces.
        let atHub = view.channelWidth(atRadius: m.inner)
        let atRim = view.channelWidth(atRadius: m.outer)
        check("couloir constant : \(round(atHub * 10) / 10) pt au moyeu "
              + "= \(round(atRim * 10) / 10) pt à la pointe",
              abs(atHub - atRim) < 0.01)
        check("couloir de 9 pt", abs(atHub - 9) < 0.01)
        check("couloir constant aussi dans la bande des réglages",
              abs(view.channelWidth(atRadius: m.optionInner)
                  - view.channelWidth(atRadius: m.optionOuter)) < 0.01)

        // Draw it once offscreen. A path that comes out empty, or a shape that
        // bleeds into the channel, would otherwise only show up on a real drag.
        view.theme = .vitrail
        view.corners = .rounded
        view.expanded = nil
        view.bloom = 1
        // `cacheDisplay` draws nothing for a view that is in no window, so the
        // bitmap is made here and `draw` is called straight into it.
        if let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(size), pixelsHigh: Int(size),
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
           let context = NSGraphicsContext(bitmapImageRep: bitmap) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.clear(CGRect(x: 0, y: 0, width: size, height: size))
            view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()

            // The bitmap's origin is top-left; the view's own y runs upward.
            func alpha(_ degrees: Double, _ radius: Double) -> CGFloat {
                let p = at(degrees, radius)
                let colour = bitmap.colorAt(x: Int(p.x.rounded()),
                                            y: Int((size - p.y).rounded()))
                return colour?.alphaComponent ?? 0
            }

            func colour(_ degrees: Double, _ radius: Double) -> NSColor? {
                let p = at(degrees, radius)
                return bitmap.colorAt(x: Int(p.x.rounded()), y: Int((size - p.y).rounded()))?
                    .usingColorSpace(.deviceRGB)
            }
            func brightness(_ degrees: Double, _ radius: Double) -> CGFloat {
                guard let c = colour(degrees, radius) else { return 0 }
                return max(c.redComponent, c.greenComponent, c.blueComponent)
            }
            /// Le halo a le droit d'y être, la peinture d'une pétale non :
            /// transparent, ou noir.
            func onlyShadow(_ degrees: Double, _ radius: Double) -> Bool {
                alpha(degrees, radius) < 0.05 || brightness(degrees, radius) < 0.2
            }

            check("le pétale est bien peint", alpha(90, onPetal) > 0.5)
            check("le moyeu est bien peint", alpha(0, 10) > 0.5)
            check("rien au-delà de la roue", alpha(90, Double(m.optionOuter) + 40) < 0.05)
            // The channel runs along the boundary between two petals. No petal
            // paint at either end means it really is a channel and not a
            // wedge. The halo falls in it, on purpose: only that.
            let boundary = 90 - stepDegrees / 2
            check("couloir sans peinture près du moyeu",
                  onlyShadow(boundary, Double(m.inner) + 8))
            // The heart is a plain circle again, set back by half a channel.
            // The ring of air it leaves is what keeps the petals' own inner
            // outline visible, so it is checked on the drawing, at a radius
            // between the heart's edge and the petals'.
            check("un anneau sans peinture autour du cœur", onlyShadow(90, 59.5))
            check("couloir sans peinture près de la pointe",
                  onlyShadow(boundary, Double(m.outer) - 8))

            // Le halo : sans décalage, donc autant dessus que dessous, et
            // prononcé.
            // Mesuré au droit de deux pétales opposées, à 12 pt du bord.
            let opposite = 90 + stepDegrees * Double(view.petals.count / 2)
            let below = alpha(opposite, Double(m.outer) + 12)
            let above = alpha(90, Double(m.outer) + 12)
            check("un halo prononcé autour de la rosace (\(Int(above * 100)) %)", above > 0.12)
            check("sans décalage : autant d'un côté que de l'autre",
                  abs(below - above) < 0.05)
            // Et l'ombre du cœur déborde sur le pied des pétales : près du
            // cœur, une pétale est plus sombre qu'en son milieu.
            let foot = brightness(90, Double(m.inner) + 6)
            let middle = brightness(90, onPetal)
            check("l'ombre du cœur déborde sur les pétales "
                  + "(\(Int(foot * 100)) % contre \(Int(middle * 100)) %)",
                  foot < middle - 0.05)
        } else {
            check("rendu hors écran disponible", false)
        }

        // The sheets stand in for a screenshot, so the heart carries its real text.
        view.ringTitle = "Convertir · image"
        view.caption = "photo.png · 5,2 Mo"
        view.setEstimate("1,2 Mo", at: 0)
        view.setEstimate("4,8 Mo", at: 1)
        view.setEstimate("812 ko", at: 2)
        view.setEstimate("604 ko", at: 3)
        view.setEstimate("6,1 Mo", at: 4)
        view.setEstimate("1,3 Mo", at: 5)

        // Six sheets of the real AppKit drawing, so the themes can be judged on
        // what the app paints rather than on a redrawing of it.
        for theme in Theme.all {
            for style in CornerStyle.allCases {
                view.theme = theme
                view.corners = style
                view.expanded = (style == .rounded) ? 0 : nil
                view.selectedOption = (style == .rounded) ? 1 : nil
                let name = "roue-\(theme.id)-\(style.rawValue).png"
                if sheet(view, to: root.appendingPathComponent(name)) {
                    say("  → \(name)")
                } else {
                    check("planche \(name)", false)
                }
            }
        }
        view.expanded = nil
        view.selectedOption = nil

        // Modifiers. The tap only listens, so anything the Finder already uses
        // during a drag has to be left alone or the file gets copied or moved
        // behind the user's back.
        check("⇧ = convertir", DragMonitor.ring(for: [.maskShift]) == .convert)
        check("⌃ = outils", DragMonitor.ring(for: [.maskControl]) == .tools)
        check("⇧⌃ = actions",
              DragMonitor.ring(for: [.maskShift, .maskControl]) == .actions)
        check("⌥ laissé au Finder, qui copie",
              DragMonitor.ring(for: [.maskAlternate]) == nil)
        check("⌥⇧ laissé au Finder aussi",
              DragMonitor.ring(for: [.maskAlternate, .maskShift]) == nil)
        check("⌘ laissé au Finder, qui déplace",
              DragMonitor.ring(for: [.maskCommand]) == nil)
        check("sans modificateur, Myosotis ne fait rien",
              DragMonitor.ring(for: []) == nil)

                // The bloom is decoration: it must never move the target under the mouse.
        view.petals = Ring.convert.petals(for: .image)
        view.expanded = nil
        view.bloom = 0.25
        check("l'animation ne déplace pas la cible",
              view.hit(at: at(90, onPetal)) == .petal(0))
        view.bloom = 1
    }

    /// Draws the wheel onto an opaque dark ground and writes it as a PNG, the
    /// way it is actually seen over a desktop.
    private static func sheet(_ view: WheelView, to url: URL) -> Bool {
        let side = Int(WheelView.diameter)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                            pixelsWide: side, pixelsHigh: side,
                                            bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(srgbRed: 0.086, green: 0.094, blue: 0.110, alpha: 1).setFill()
        NSBezierPath(rect: view.bounds).fill()
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: url)) != nil
    }

    // MARK: - PDF checks
    //
    // A PDF that opens is not proof: these count pages, read page sizes back and
    // measure that the dpi setting changes the file.

    /// Adds a page holding a 1600 × 1200 photo-like picture, stored the way
    /// Quartz stores a drawn bitmap: losslessly, so it weighs what a scan does.
    /// Gradients plus a little noise, so JPEG has something real to gain.
    static func appendPhotoPage(to url: URL) -> Bool {
        guard let document = PDFDocument(url: url) else { return false }
        let width = 1600, height = 1200
        guard let bitmap = CGContext(data: nil, width: width, height: height,
                                     bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = bitmap.data else { return false }
        let row = bitmap.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: row * height)
        var seed: UInt32 = 7
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Int(seed >> 28)
                let at = y * row + x * 4
                pixels[at] = UInt8((x * 255 / width + noise) & 255)
                pixels[at + 1] = UInt8((y * 255 / height + noise) & 255)
                pixels[at + 2] = UInt8(((x + y) * 255 / (width + height)) & 255)
            }
        }
        guard let picture = bitmap.makeImage() else { return false }

        let pageURL = url.deletingLastPathComponent()
            .appendingPathComponent(".photo-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: pageURL) }
        var box = CGRect(x: 0, y: 0, width: 595.276, height: 841.890)
        guard let pdf = CGContext(pageURL as CFURL, mediaBox: &box, nil) else { return false }
        pdf.beginPDFPage(nil)
        pdf.draw(picture, in: CGRect(x: 40, y: 200, width: 515, height: 386))
        pdf.endPDFPage()
        pdf.closePDF()

        guard let page = PDFDocument(url: pageURL)?.page(at: 0) else { return false }
        document.insert(page, at: document.pageCount)
        // Not `write(to:)`: it goes through a temporary file named after the
        // document, and two parts running side by side both have a fixture-1.
        guard let bytes = document.dataRepresentation() else { return false }
        return (try? bytes.write(to: url)) != nil
    }

    /// A photo-like fixture: noise over a gradient, so lossless compression
    /// has nothing to hold on to -- exactly what a real photo is to Flate.
    private static func noisyPhoto(width: Int, height: Int, alpha: Bool) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: alpha ? CGImageAlphaInfo.premultipliedLast.rawValue
                                                    : CGImageAlphaInfo.noneSkipLast.rawValue),
              let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var seed: UInt32 = 12345
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Int(seed >> 26)
                let i = y * ctx.bytesPerRow + x * 4
                pixels[i] = UInt8(min(255, x * 200 / width + noise))
                pixels[i + 1] = UInt8(min(255, y * 200 / height + noise))
                pixels[i + 2] = UInt8(min(255, 90 + noise * 2))
                pixels[i + 3] = alpha ? (x < width / 2 ? 255 : 0) : 255
            }
        }
        return ctx.makeImage()
    }

    /// Un Word dont la mise en page vient des styles et de la section :
    /// AppKit la perd, DocxStyles doit la remettre.
    private static let wordParts: [String: String] = {
        let w = #"xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships""#
        let body = (1...90).map { "<w:p><w:r><w:t>Paragraphe \($0) du corps de la lettre, assez long pour remplir.</w:t></w:r></w:p>" }.joined()
        return [
            "[Content_Types].xml": #"<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/><Override PartName="/word/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/></Types>"#,
            "_rels/.rels": #"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>"#,
            "word/_rels/document.xml.rels": #"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/></Relationships>"#,
            "word/theme/theme1.xml": #"<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:themeElements><a:fontScheme><a:majorFont><a:latin typeface="Georgia"/></a:majorFont><a:minorFont><a:latin typeface="Calibri"/></a:minorFont></a:fontScheme></a:themeElements></a:theme>"#,
            "word/styles.xml": "<w:styles \(w)>" + #"<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:asciiTheme="minorHAnsi"/><w:sz w:val="22"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="200" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:pPr><w:spacing w:after="140"/></w:pPr></w:style><w:style w:type="paragraph" w:styleId="Heading1"><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:before="240"/></w:pPr><w:rPr><w:rFonts w:asciiTheme="majorHAnsi"/><w:b/><w:color w:val="2F5496"/><w:sz w:val="32"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Header"><w:basedOn w:val="Normal"/><w:pPr><w:tabs><w:tab w:val="center" w:pos="4536"/><w:tab w:val="right" w:pos="9072"/></w:tabs></w:pPr></w:style></w:styles>"#,
            "word/header1.xml": "<w:hdr \(w)>" + #"<w:p><w:pPr><w:pStyle w:val="Header"/><w:jc w:val="right"/></w:pPr><w:r><w:t xml:space="preserve">Page </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText> PAGE </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>9</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r><w:r><w:t xml:space="preserve"> sur </w:t></w:r><w:fldSimple w:instr="NUMPAGES"><w:r><w:t>9</w:t></w:r></w:fldSimple></w:p></w:hdr>"#,
            "word/document.xml": "<w:document \(w)><w:body>" + #"<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Objet du courrier</w:t></w:r></w:p>"# + body + #"<w:sectPr><w:headerReference w:type="default" r:id="rId2"/><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/><w:pgMar w:top="1417" w:right="1417" w:bottom="1417" w:left="1417" w:header="708" w:footer="708"/></w:sectPr></w:body></w:document>"#,
        ]
    }()

    /// Zips files into an archive, as Word and LibreOffice do.
    private static func zip(_ parts: [String: String], to archive: URL, first: String? = nil) -> Bool {
        let folder = archive.deletingPathExtension().appendingPathExtension("parts")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: archive)
        for (name, content) in parts {
            let file = folder.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? content.write(to: file, atomically: true, encoding: .utf8)
        }
        let names = (first.map { [$0] } ?? []) + parts.keys.filter { $0 != first }.sorted()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = folder
        process.arguments = ["-q", "-X", archive.path] + names
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func docxStyleChecks(in root: URL) async {
        let read = DocxStyles.parse { wordParts[$0] }
        let normal = read.resolve(read.defaultStyle)
        check("docx : espace après du style Normal (7 pt)", normal.after == 7)
        check("docx : interligne 1,15", abs((normal.line ?? 0) - 1.15) < 0.001)
        check("docx : taille 11 pt, police du thème", normal.size == 11 && normal.font == "Calibri")
        let heading = read.resolve("Heading1")
        check("docx : Titre 1 hérite de Normal et s'en distingue",
              heading.bold == true && heading.size == 16 && heading.after == 7
                && heading.before == 12 && heading.font == "Georgia")
        check("docx : marges et orientation",
              abs((read.margins?.left ?? 0) - 70.85) < 0.01 && read.landscape)
        check("docx : en-tête avec ses numéros de page",
              read.header.first?.text == "Page \(DocxStyles.pageToken) sur \(DocxStyles.pagesToken)")

        let times = NSFont(name: "Times-Roman", size: 12) ?? .systemFont(ofSize: 12)
        let right = NSMutableParagraphStyle()
        right.alignment = .right
        right.paragraphSpacing = 3
        let text = NSMutableAttributedString(
            string: "Objet du courrier\nParagraphe 1 du corps de la lettre, assez long pour remplir.\nAilleurs\n",
            attributes: [.font: times])
        let second = NSRange(location: 18, length: 61)
        text.addAttribute(.paragraphStyle, value: right, range: second)
        let out = read.apply(to: text)
        let title = out.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let body = out.attribute(.font, at: 18, effectiveRange: nil) as? NSFont
        let kept = out.attribute(.paragraphStyle, at: 18, effectiveRange: nil) as? NSParagraphStyle
        let other = out.attribute(.paragraphStyle, at: 80, effectiveRange: nil) as? NSParagraphStyle
        check("docx : titre en gras, 16 pt, en couleur",
              title?.pointSize == 16 && NSFontManager.shared.traits(of: title!).contains(.boldFontMask)
                && out.attribute(.foregroundColor, at: 0, effectiveRange: nil) != nil)
        check("docx : corps en 11 pt, plus en Times", body?.pointSize == 11 && body?.familyName != "Times")
        check("docx : ce que le paragraphe dit lui-même est gardé",
              kept?.paragraphSpacing == 3 && kept?.alignment == .right)
        check("docx : un paragraphe nu reçoit le style Normal", other?.paragraphSpacing == 7)

        // De bout en bout : un vrai .docx, paysage, avec en-tête numéroté.
        let docx = root.appendingPathComponent("styles-test.docx")
        let pdf = root.appendingPathComponent("styles-test.pdf")
        if zip(wordParts, to: docx), await MainActor.run(body: {
            PDFJobs.documentToPDF(docx, paper: .a4, to: pdf) }) != nil,
           let document = PDFDocument(url: pdf), document.pageCount >= 2,
           let page = document.page(at: 1) {
            let bounds = page.bounds(for: .mediaBox)
            check("docx → PDF : la page reste en paysage", bounds.width > bounds.height)
            check("docx → PDF : en-tête « Page 2 sur N » sur la page 2",
                  page.string?.contains("Page 2 sur \(document.pageCount)") == true)
        } else {
            check("docx → PDF : document de test converti", false)
        }

        // Markdown : plus de # ni de ** dans le PDF.
        if let md = MarkdownText.render("# Titre\n\nDu **gras** et de l'*italique*.\n\n- un\n- deux\n") {
            let size = (md.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize
            check("markdown : balises retirées", !md.string.contains("#") && !md.string.contains("**"))
            check("markdown : titre en grand, puces", size == 22 && md.string.contains("•\tun"))
        } else {
            check("markdown lu", false)
        }

        // OpenDocument : un paragraphe sans style reprend le style par défaut.
        let odt = root.appendingPathComponent("styles-test.odt")
        let office = #"xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" office:version="1.2""#
        let parts = [
            "mimetype": "application/vnd.oasis.opendocument.text",
            "META-INF/manifest.xml": #"<?xml version="1.0" encoding="UTF-8"?><manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2"><manifest:file-entry manifest:full-path="/" manifest:media-type="application/vnd.oasis.opendocument.text"/><manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/><manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/></manifest:manifest>"#,
            "styles.xml": "<office:document-styles \(office)>" + #"<office:styles><style:default-style style:family="paragraph"><style:paragraph-properties fo:margin-bottom="0.5cm"/><style:text-properties fo:font-size="11pt"/></style:default-style></office:styles></office:document-styles>"#,
            "content.xml": "<office:document-content \(office)>" + #"<office:body><office:text><text:p>Sans style.</text:p></office:text></office:body></office:document-content>"#,
        ]
        if zip(parts, to: odt, first: "mimetype"),
           let raw = try? NSAttributedString(url: odt, options: [.documentType: NSAttributedString.DocumentType.openDocument],
                                             documentAttributes: nil) {
            let fixed = DocxStyles.readODT(odt).apply(to: raw)
            let spacing = (fixed.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
            let size = (fixed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize
            check("odt : paragraphe sans style mis au style par défaut", abs(spacing - 14.17) < 0.05 && size == 11)
        } else {
            check("odt de test lu", false)
        }
    }

    private static func photoInPDFChecks(in root: URL) async {
        guard let opaque = noisyPhoto(width: 2000, height: 1500, alpha: false),
              let cutout = noisyPhoto(width: 800, height: 600, alpha: true) else {
            check("photo de test pour le PDF", false)
            return
        }
        func size(_ url: URL) -> Int {
            (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        }
        func hasJPEG(_ url: URL) -> Bool {
            guard let data = try? Data(contentsOf: url) else { return false }
            return data.range(of: Data("DCTDecode".utf8)) != nil
        }

        // Le HEIF n'a pas d'encodeur sur toutes les machines (la CI en est
        // une) : sans lui, le cas est ignoré et le JPEG le remplace.
        var photos: [(String, URL)] = []
        let heic = root.appendingPathComponent("iphone.heic")
        if write(opaque, to: heic, type: "public.heic") { photos.append(("HEIF", heic)) }
        else {
            skips += 1
            say("  - photo HEIF → PDF : ignoré (pas d'encodeur HEIF sur cette machine)")
        }
        let jpeg = root.appendingPathComponent("photo.jpg")
        if write(opaque, to: jpeg, type: "public.jpeg") { photos.append(("JPEG", jpeg)) }

        // L'ancien chemin, pour comparer : l'image décodée dessinée telle
        // quelle, donc rangée sans perte.
        let lossless = root.appendingPathComponent("photo-sans-perte.pdf")
        var box = CGRect(x: 0, y: 0, width: opaque.width, height: opaque.height)
        if let context = CGContext(lossless as CFURL, mediaBox: &box, nil) {
            context.beginPDFPage(nil)
            context.draw(opaque, in: box)
            context.endPDFPage()
            context.closePDF()
        }
        let before = size(lossless)

        for (name, photo) in photos {
            let pdf = root.appendingPathComponent("photo-\(name).pdf")
            guard PDFJobs.imagesToPDF([photo], paper: .fit, to: pdf) != nil else {
                check("photo \(name) → PDF", false)
                continue
            }
            let ratio = Double(size(pdf)) / Double(max(size(photo), 1))
            check("photo \(name) → PDF en JPEG (\(size(pdf) / 1000) Ko contre "
                  + "\(before / 1000) Ko sans perte, \(round(ratio * 10) / 10) × l'original)",
                  hasJPEG(pdf) && size(pdf) * 3 < before)
        }

        let png = root.appendingPathComponent("detoure.png")
        if write(cutout, to: png, type: "public.png") {
            let pdf = root.appendingPathComponent("detoure.pdf")
            if PDFJobs.imagesToPDF([png], paper: .fit, to: pdf) != nil {
                check("une image détourée garde sa transparence (pas de JPEG)", !hasJPEG(pdf))
            } else {
                check("image détourée → PDF", false)
            }
        }
    }

    private static func pdfChecks(image: URL, documents: [URL], in root: URL) async {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // A photo into a PDF: one page per image, sized to the paper.
        let a4 = root.appendingPathComponent("photo-a4.pdf")
        guard PDFJobs.imagesToPDF([image, image], paper: .a4, to: a4) != nil else {
            check("image → PDF", false)
            return
        }
        check("image → PDF : une page par image", PDFJobs.pageCount(a4) == 2)
        check("image → PDF : page A4", isA4(a4))

        // Pixel-for-pixel paper: the page must follow the image, not the sheet.
        let raw = root.appendingPathComponent("photo-pixels.pdf")
        if PDFJobs.imagesToPDF([image], paper: .fit, to: raw) != nil,
           let box = firstPageSize(raw) {
            check("image → PDF pixels : page à la taille de l'image",
                  Int(box.width.rounded()) == 1600 && Int(box.height.rounded()) == 1000)
        } else {
            check("image → PDF pixels", false)
        }

        // The estimate shown on the petal has to be the file, not a guess.
        if let estimated = PDFJobs.imagesToPDFSize([image, image], paper: .a4) {
            let real = (try? FileManager.default.attributesOfItem(atPath: a4.path)[.size]
                as? Int) ?? nil
            if let real {
                let drift = abs(Double(estimated - real)) / Double(real)
                check("estimation PDF exacte (écart \(percent(drift)))", drift < 0.02)
            } else {
                check("estimation PDF : taille réelle illisible", false)
            }
        } else {
            check("estimation PDF disponible", false)
        }

        // Une photo va dans le PDF en JPEG, pas pixel pour pixel : une photo
        // HEIF d'iPhone de 2 Mo sortait en PDF de 25 Mo. Une image qui a une
        // vraie transparence, elle, reste sans perte.
        await photoInPDFChecks(in: root)
        await docxStyleChecks(in: root)

        // A long document has to paginate rather than clip.
        for document in documents {
            let target = root.appendingPathComponent(
                "\(document.deletingPathExtension().lastPathComponent)-\(document.pathExtension).pdf")
            guard let written = await MainActor.run(body: {
                PDFJobs.documentToPDF(document, paper: .a4, to: target)
            }) else {
                check("\(document.pathExtension) → PDF", false)
                continue
            }
            let pages = PDFJobs.pageCount(written) ?? 0
            check("\(document.pathExtension) → PDF : \(pages) pages, pas une seule",
                  pages > 1)
            let text = PDFDocument(url: written)?.string ?? ""
            check("\(document.pathExtension) → PDF : le texte est dans le PDF",
                  text.contains("Paragraphe 1"))
        }

        guard let source = documents.first,
              let big = await MainActor.run(body: {
                  PDFJobs.documentToPDF(source, paper: .a4,
                                        to: root.appendingPathComponent("source.pdf"))
              }) else {
            check("PDF de travail", false)
            return
        }

        // dpi has to actually move the needle, in the right direction.
        let coarse = root.appendingPathComponent("c72.pdf")
        let fine = root.appendingPathComponent("c300.pdf")
        let a = PDFJobs.compressPDF(big, dpi: 72, quality: 0.45, to: coarse)
        let b = PDFJobs.compressPDF(big, dpi: 300, quality: 0.9, to: fine)
        if a != nil, b != nil, let low = size(coarse), let high = size(fine) {
            check("compression : 72 dpi plus léger que 300 dpi (\(bytes(low)) < \(bytes(high)))",
                  low < high)
            check("compression : même nombre de pages",
                  PDFJobs.pageCount(coarse) == PDFJobs.pageCount(big))
        } else {
            check("compression PDF", false)
        }

        // Lighten: pictures re-encoded, text left as text. The source is the
        // text PDF plus one page carrying an uncompressed photo, as a scan
        // would: text that must survive, and a picture worth shrinking.
        do {
            let mixed = root.appendingPathComponent("texte-et-photo.pdf")
            try? FileManager.default.copyItem(at: big, to: mixed)
            let light = root.appendingPathComponent("allege.pdf")
            if appendPhotoPage(to: mixed),
               PDFJobs.lightenPDF(mixed, dpi: 150, quality: 0.7, to: light) != nil,
               let before = size(mixed), let after = size(light) {
                check("alléger : la photo s'allège (\(bytes(before)) → \(bytes(after)))",
                      after < before)
                check("alléger : le texte reste du texte",
                      (PDFDocument(url: light)?.string ?? "").contains("Paragraphe 1"))
                check("alléger : même nombre de pages",
                      PDFJobs.pageCount(light) == PDFJobs.pageCount(mixed))
                let low = root.appendingPathComponent("allege-100.pdf")
                let high = root.appendingPathComponent("allege-200.pdf")
                if PDFJobs.lightenPDF(mixed, dpi: 100, quality: 0.55, to: low) != nil,
                   PDFJobs.lightenPDF(mixed, dpi: 200, quality: 0.85, to: high) != nil,
                   let small = size(low), let large = size(high) {
                    check("alléger : 100 dpi plus léger que 200 dpi (\(bytes(small)) < \(bytes(large)))",
                          small < large)
                } else {
                    check("alléger à 100 et 200 dpi", false)
                }
            } else {
                check("alléger un PDF texte et photo", false)
            }
        }

        // A "smaller" petal never delivers a heavier file. Turning a text PDF
        // into 300 dpi pictures is the textbook case; whichever way the sizes
        // fall, the petal must agree with them.
        do {
            let folder = root.appendingPathComponent("plus-gros", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let source = folder.appendingPathComponent("texte.pdf")
            try? FileManager.default.copyItem(at: big, to: source)
            let probe = root.appendingPathComponent("sonde-300.pdf")
            _ = PDFJobs.compressPDF(source, dpi: 300, quality: 0.9, to: probe)
            let heavier = (size(probe) ?? 0) >= (size(source) ?? 0)

            let petal = Petal(label: "test", sub: nil, action: .pdfCompress(dpi: 300, quality: 0.9))
            let before = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            let outcome = await Converter.execute(petal, on: [source]) { _ in }
            let after = Set(FileManager.default.enumerator(atPath: folder.path)?
                .compactMap { $0 as? String }.filter { $0.hasSuffix(".pdf") } ?? [])
            let produced = after.subtracting(before)
            if heavier {
                check("plus gros que l'original : rien d'écrit (\(outcome.message))",
                      produced.isEmpty && outcome.done == 0)
                check("et l'original est toujours là",
                      FileManager.default.fileExists(atPath: source.path))
            } else {
                check("plus léger que l'original : écrit", produced.count == 1 && outcome.done == 1)
            }
        }

        // Pages out, one image per page.
        let images = PDFJobs.pdfToImages(big, type: .png, dpi: 72)
        check("PDF → PNG : une image par page",
              images.count == (PDFJobs.pageCount(big) ?? -1))
        let firstOnly = PDFJobs.pdfToImages(big, type: .jpeg, dpi: 72, onlyFirst: true)
        check("PDF → 1re page seulement", firstOnly.count == 1)

        // Merge: pages add up.
        let merged = root.appendingPathComponent("merged.pdf")
        if PDFJobs.mergePDFs([big, big], to: merged) != nil {
            check("fusion : les pages s'additionnent",
                  PDFJobs.pageCount(merged) == (PDFJobs.pageCount(big) ?? 0) * 2)
        } else {
            check("fusion PDF", false)
        }

        // Text layer.
        let txt = root.appendingPathComponent("layer.txt")
        if PDFJobs.pdfText(big, to: txt) != nil,
           let read = try? String(contentsOf: txt, encoding: .utf8) {
            check("couche texte extraite", read.contains("Paragraphe 1"))
        } else {
            check("couche texte extraite", false)
        }

        // An image-only PDF has no text layer, and must say so rather than
        // write an empty file.
        let scan = root.appendingPathComponent("scan.pdf")
        if PDFJobs.imagesToPDF([image], paper: .a4, to: scan) != nil {
            check("PDF sans texte : aucune extraction",
                  PDFJobs.pdfText(scan, to: root.appendingPathComponent("scan.txt")) == nil)
        }
    }

    private static func isA4(_ url: URL) -> Bool {
        guard let box = firstPageSize(url) else { return false }
        let long = max(box.width, box.height)
        let short = min(box.width, box.height)
        return abs(long - 841.89) < 1.5 && abs(short - 595.276) < 1.5
    }

    private static func firstPageSize(_ url: URL) -> CGSize? {
        guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
        return page.bounds(for: .mediaBox).size
    }

    private static func size(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
    }

    private static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    private static func percent(_ value: Double) -> String {
        String(format: "%.1f %%", value * 100)
    }

    // MARK: - Fixtures

    /// A multi-page text document in whichever format AppKit can write, so the
    /// Word -> PDF path is exercised on a real file of that format.
    @MainActor
    private static func makeDocument(in directory: URL, format: TextOut) -> URL? {
        let body = NSMutableAttributedString(string: "Myosotis\n", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 22),
            .foregroundColor: NSColor.black
        ])
        for index in 1...60 {
            body.append(NSAttributedString(
                string: "Paragraphe \(index) : du texte assez long pour que la mise en "
                      + "page occupe plusieurs pages et que la pagination soit testée.\n",
                attributes: [.font: NSFont.systemFont(ofSize: 11),
                             .foregroundColor: NSColor.black]))
        }
        guard let data = try? body.data(
            from: NSRange(location: 0, length: body.length),
            documentAttributes: [.documentType: format.documentType]) else { return nil }
        let url = directory.appendingPathComponent("fixture.\(format.ext)")
        return (try? data.write(to: url)) == nil ? nil : url
    }

    private static func makeImage(in directory: URL) -> URL? {
        guard let image = gradient(width: 1600, height: 1000, bits: 8) else { return nil }
        let url = directory.appendingPathComponent("fixture.png")
        return write(image, to: url, type: "public.png") ? url : nil
    }

    /// A short EXR sequence with a deliberate hole, to exercise the gap check.
    private static func makeSequence(in directory: URL, named: String = "seq") -> URL? {
        let folder = directory.appendingPathComponent(named)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let image = gradient(width: 640, height: 360, bits: 16) else { return nil }

        var first: URL?
        for number in 1001...1012 where number != 1005 {   // 1005 is the hole
            let url = folder.appendingPathComponent(String(format: "shot_%04d.exr", number))
            guard write(image, to: url, type: "com.ilm.openexr-image") else { return nil }
            if first == nil { first = url }
        }
        return first
    }

    /// Above 16 Mpx the estimator switches to a proxy, so the test needs a
    /// fixture on the far side of that line, with enough detail that the
    /// extrapolation is not trivially right.
    private static func makeLargeImage(in directory: URL) -> URL? {
        let width = 5200, height = 3400           // 17,7 Mpx
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        var seed: UInt32 = 0x1234_5678
        for y in stride(from: 0, to: height, by: 17) {
            for x in stride(from: 0, to: width, by: 17) {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let n = Double(seed >> 8 & 0xFF) / 255
                ctx.setFillColor(CGColor(red: n, green: Double(y) / Double(height),
                                         blue: Double(x) / Double(width), alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: 17, height: 17))
            }
        }
        guard let image = ctx.makeImage() else { return nil }
        let url = directory.appendingPathComponent("fixture-large.png")
        return write(image, to: url, type: "public.png") ? url : nil
    }

    private static func gradient(width: Int, height: Int, bits: Int) -> CGImage? {
        let info = bits == 16
            ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            : CGImageAlphaInfo.premultipliedLast.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: bits, bytesPerRow: 0,
                                  space: space, bitmapInfo: info) else { return nil }
        for x in stride(from: 0, to: width, by: 8) {
            let t = Double(x) / Double(width)
            ctx.setFillColor(CGColor(red: t, green: 0.35, blue: 1 - t, alpha: 1))
            ctx.fill(CGRect(x: x, y: 0, width: 8, height: height))
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: width / 12, y: height / 10, width: width / 5, height: height / 5))
        return ctx.makeImage()
    }

    private static func write(_ image: CGImage, to url: URL, type: String) -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, type as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination)
    }

    private static func makeTone(in directory: URL) -> URL? {
        let url = directory.appendingPathComponent("fixture.wav")
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 44_100.0,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        guard let file = try? AVAudioFile(forWriting: url, settings: settings) else { return nil }
        let frames = AVAudioFrameCount(44_100 * 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: frames),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = frames
        for channel in 0..<Int(file.processingFormat.channelCount) {
            let samples = channels[channel]
            // A pure sine compresses to almost nothing, which hides any bitrate
            // setting. Half noise keeps the encoder honest.
            var seed: UInt32 = 0x9E3779B9 &+ UInt32(channel)
            for i in 0..<Int(frames) {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Float(Int32(bitPattern: seed)) / Float(Int32.max)
                let tone = sinf(2 * .pi * 440 * Float(i) / 44_100)
                samples[i] = 0.25 * tone + 0.25 * noise
            }
        }
        do { try file.write(from: buffer) } catch { return nil }
        return url
    }

    /// 22 050 Hz, mono -- what `say` writes, and what most voice recordings
    /// are. Kept apart from `makeTone` (44 100 Hz stereo) because the AAC
    /// failure only shows on a low sample rate.
    private static func makeVoiceTone(in directory: URL) -> URL? {
        let url = directory.appendingPathComponent("fixture-voix.wav")
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 22_050.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        guard let file = try? AVAudioFile(forWriting: url, settings: settings) else { return nil }
        let frames = AVAudioFrameCount(22_050 * 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: frames),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = frames
        var seed: UInt32 = 0x9E3779B9
        for i in 0..<Int(frames) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(Int32(bitPattern: seed)) / Float(Int32.max)
            let tone = sinf(2 * .pi * 220 * Float(i) / 22_050)
            channels[0][i] = 0.25 * tone + 0.25 * noise
        }
        do { try file.write(from: buffer) } catch { return nil }
        return url
    }

    private static func makeSilentVideo(in directory: URL) async -> URL? {
        let url = directory.appendingPathComponent("fixture-silent.mov")
        try? FileManager.default.removeItem(at: url)

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 1280,
            AVVideoHeightKey: 720
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: 1280,
                kCVPixelBufferHeightKey as String: 720
            ])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        let frameCount = 60
        guard let pool = adaptor.pixelBufferPool else { return nil }
        for frame in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try? await Task.sleep(nanoseconds: 4_000_000)
            }
            guard let buffer = makeFrame(pool: pool, frame: frame, of: frameCount) else { return nil }
            guard adaptor.append(buffer,
                                 withPresentationTime: CMTime(value: CMTimeValue(frame),
                                                              timescale: 30)) else { return nil }
        }
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        return writer.status == .completed ? url : nil
    }

    private static func makeFrame(pool: CVPixelBufferPool,
                                  frame: Int,
                                  of total: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                  width: CVPixelBufferGetWidth(buffer),
                                  height: CVPixelBufferGetHeight(buffer),
                                  bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }

        let t = Double(frame) / Double(total)
        ctx.setFillColor(CGColor(red: 0.10, green: 0.12, blue: 0.18, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        ctx.setFillColor(CGColor(red: 0.95, green: 0.45, blue: 0.20, alpha: 1))
        ctx.fill(CGRect(x: 40 + t * 1000, y: 300, width: 200, height: 120))
        return buffer
    }

    /// Glue the silent clip and the tone into one file, so the video fixture has
    /// an audio track for "sans audio" and "audio seul".
    private static func mux(video: URL, audio: URL, in directory: URL) async -> URL? {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        do {
            let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
            let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
            guard let videoTrack = videoTracks.first, let audioTrack = audioTracks.first,
                  let v = composition.addMutableTrack(withMediaType: .video,
                            preferredTrackID: kCMPersistentTrackID_Invalid),
                  let a = composition.addMutableTrack(withMediaType: .audio,
                            preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let videoDuration = try await videoAsset.load(.duration)
            let audioDuration = try await audioAsset.load(.duration)
            try v.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration),
                                  of: videoTrack, at: .zero)
            try a.insertTimeRange(CMTimeRange(start: .zero,
                                              duration: CMTimeMinimum(videoDuration, audioDuration)),
                                  of: audioTrack, at: .zero)
        } catch {
            return nil
        }

        let url = directory.appendingPathComponent("fixture.mov")
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(asset: composition,
                                                 presetName: AVAssetExportPresetPassthrough)
        else { return nil }
        session.outputURL = url
        session.outputFileType = .mov
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        return session.status == .completed ? url : nil
    }

    // MARK: -

    private static func say(_ text: String) {
        print(text)
        fflush(stdout)
    }
}
