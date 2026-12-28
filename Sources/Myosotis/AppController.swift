import AppKit
import OSLog

/// Main-actor isolated: every member touches AppKit, and the shelf panel and
/// the folder service are main-actor types.
@MainActor
final class AppController: NSObject, NSApplicationDelegate {

    private static let log = Logger(subsystem: "dev.local.myosotis", category: "permission")

    private var statusItem: NSStatusItem!
    private var loginItem: NSMenuItem?
    private var autoOpenItem: NSMenuItem?
    private var dragMovesItem: NSMenuItem?
    private var updateItem: NSMenuItem?
    private let updates = UpdateController()
    private var stateItem: NSMenuItem!
    private let monitor = DragMonitor()
    private let wheel = WheelController()
    private let toast = ToastController()
    private var permissionTimer: Timer?
    private var appearanceItem: NSMenuItem?
    private var originalsItem: NSMenuItem?
    private var shelfItem: NSMenuItem?
    private var recipesItem: NSMenuItem?
    private var watchItem: NSMenuItem?
    private let shelf = ShelfController()
    private lazy var shelfTab = ShelfTabController(shelf: shelf)
    private var tabSideItem: NSMenuItem?
    private var shakeItem: NSMenuItem?
    private let help = HelpWindow()
    private let folders = FolderService()

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildStatusItem()
        wireMonitor()
        Converter.shelfDidChange = { [weak self] in self?.shelf.shelfDidChange() }
        shelfTab.start()
        folders.onReport = { [weak self] text in self?.toast.show(text) }
        folders.reload()
        startOrAskForPermission()
        updates.checkOnLaunch()
        // Last, and only the first time: nothing about this app is guessable,
        // and the permission dialog has had its turn by now.
        help.showIfFirstRun()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        folders.stop()
    }

    // MARK: - Menu bar

    private func buildStatusItem() {
        // Changing language builds the whole menu again, and NSStatusBar keeps
        // the old item alive: without this, a second icon appears in the bar.
        if let existing = statusItem { NSStatusBar.system.removeStatusItem(existing) }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "circle.hexagongrid",
                                   accessibilityDescription: "Myosotis")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        stateItem = NSMenuItem(title: "…", action: nil, keyEquivalent: "")
        stateItem.isEnabled = false
        menu.addItem(stateItem)

        let hint = NSMenuItem(title: L("Drag a file + ⇧ convert · ⌃ tools · ⇧⌃ actions"),
                              action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)

        let keys = NSMenuItem(title: L("In the wheel: arrows move · Space settings · ⏎ run · ⎋ cancel"),
                              action: nil, keyEquivalent: "")
        keys.isEnabled = false
        menu.addItem(keys)

        menu.addItem(.separator())

        let missing = Converter.ffmpegPath == nil
        let ffmpegItem = NSMenuItem(
            title: missing ? L("ffmpeg: missing — click to install")
                           : L("ffmpeg: ready"),
            action: missing ? #selector(explainFFmpeg) : nil, keyEquivalent: "")
        ffmpegItem.target = missing ? self : nil
        ffmpegItem.isEnabled = missing
        menu.addItem(ffmpegItem)

        menu.addItem(buildAppearanceItem())
        menu.addItem(buildOriginalsItem())
        menu.addItem(buildLanguageItem())

        let login = NSMenuItem(title: L("Open at login"),
                               action: #selector(toggleLoginItem),
                               keyEquivalent: "")
        login.target = self
        loginItem = login
        menu.addItem(login)
        refreshLoginItem()

        menu.addItem(.separator())

        let shelfEntry = NSMenuItem(title: L("Shelf"), action: #selector(toggleShelf),
                                    keyEquivalent: "")
        shelfEntry.target = self
        shelfItem = shelfEntry
        menu.addItem(shelfEntry)

        let autoOpen = NSMenuItem(title: L("Open the shelf on drop"),
                                  action: #selector(toggleShelfAutoOpen),
                                  keyEquivalent: "")
        autoOpen.target = self
        autoOpen.state = ShelfStore.autoOpen ? .on : .off
        autoOpenItem = autoOpen
        menu.addItem(autoOpen)

        let dragMoves = NSMenuItem(title: L("Dragging out moves the file"),
                                   action: #selector(toggleShelfDragMoves),
                                   keyEquivalent: "")
        dragMoves.target = self
        dragMoves.state = ShelfStore.dragMoves ? .on : .off
        dragMovesItem = dragMoves
        menu.addItem(dragMoves)

        let side = NSMenuItem(title: L("Edge tab"), action: nil, keyEquivalent: "")
        side.submenu = buildTabSideMenu()
        tabSideItem = side
        menu.addItem(side)

        let shake = NSMenuItem(title: L("Shake a dragged file to shelve it"),
                               action: #selector(toggleShake), keyEquivalent: "")
        shake.target = self
        shake.state = ShelfStore.shakeToShelve ? .on : .off
        shakeItem = shake
        menu.addItem(shake)

        menu.addItem(buildRecipesItem())
        menu.addItem(buildWatchItem())
        menu.addItem(.separator())

        if updates.isUsable {
            let update = NSMenuItem(title: updates.menuTitle,
                                    action: #selector(clickUpdate), keyEquivalent: "")
            update.target = self
            updateItem = update
            menu.addItem(update)
        }

        let howTo = NSMenuItem(title: L("How it works…"),
                               action: #selector(showHelp), keyEquivalent: "")
        howTo.target = self
        menu.addItem(howTo)

        let accessibility = NSMenuItem(title: L("Accessibility settings…"),
                                       action: #selector(openAccessibilitySettings),
                                       keyEquivalent: "")
        accessibility.target = self
        menu.addItem(accessibility)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: L("Quit Myosotis"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        menu.delegate = self
        statusItem.menu = menu
        refreshState()
    }

    private func refreshState() {
        if monitor.isRunning {
            stateItem.title = L("Myosotis — idle")
        } else if DragMonitor.hasAccessibilityPermission() {
            // Ticked in System Settings, yet the tap was refused. Almost always a
            // grant recorded against an earlier build's ad-hoc signature.
            stateItem.title = L("Myosotis — allowed, but the tap is refused")
        } else {
            stateItem.title = L("Myosotis — access refused")
        }
    }

    /// Goes to the unified log, so the cause can be read back with `log show`.
    /// A bundled app's `print` output has nowhere to go.
    private func logState(_ moment: String) {
        let trusted = DragMonitor.hasAccessibilityPermission()
        let tap = monitor.isRunning
        let bundle = Bundle.main.bundlePath
        Self.log.notice("\(moment, privacy: .public) trusted=\(trusted, privacy: .public) tap=\(tap, privacy: .public) bundle=\(bundle, privacy: .public)")
    }

    private func buildOriginalsItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Originals"), action: nil, keyEquivalent: "")
        item.submenu = buildOriginalsMenu()
        originalsItem = item
        return item
    }

    private func buildOriginalsMenu() -> NSMenu {
        let submenu = NSMenu()
        for policy in OriginalPolicy.allCases {
            let entry = NSMenuItem(title: policy.label,
                                   action: #selector(pickOriginals(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = policy.rawValue
            entry.state = (Settings.originals == policy) ? .on : .off
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        let note = NSMenuItem(title: L("The Trash, never a permanent delete"),
                              action: nil, keyEquivalent: "")
        note.isEnabled = false
        submenu.addItem(note)
        return submenu
    }

    @objc private func pickOriginals(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let policy = OriginalPolicy(rawValue: raw) else { return }
        Settings.originals = policy
        originalsItem?.submenu = buildOriginalsMenu()
        toast.show(policy.label)
    }

    private func buildLanguageItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Language"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for lang in Lang.allCases {
            let entry = NSMenuItem(title: lang.label,
                                   action: #selector(pickLanguage(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = lang.rawValue
            entry.state = (Loc.preference == lang) ? .on : .off
            submenu.addItem(entry)
        }
        item.submenu = submenu
        return item
    }

    @objc private func pickLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = Lang(rawValue: raw) else { return }
        Loc.preference = lang
        // Every title in the menu bar was resolved when it was built, so the
        // whole menu is thrown away and built again rather than walked.
        buildStatusItem()
        // The new menu's state line still reads "…" until something fills it.
        refreshState()
        shelf.relabel()
        help.relabel()
        toast.show(Loc.resolved == .fr ? "Français" : "English")
    }

    private func buildAppearanceItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Appearance"), action: nil, keyEquivalent: "")
        item.submenu = buildAppearanceMenu()
        appearanceItem = item
        return item
    }

    private func buildAppearanceMenu() -> NSMenu {
        let submenu = NSMenu()

        for theme in Theme.all {
            let entry = NSMenuItem(title: theme.label,
                                   action: #selector(pickTheme(_:)), keyEquivalent: "")
            entry.image = ThemeSwatch.rosette(theme)
            entry.target = self
            entry.representedObject = theme.id
            entry.state = (ThemeStore.theme.id == theme.id) ? .on : .off
            submenu.addItem(entry)
        }

        submenu.addItem(.separator())

        for style in CornerStyle.allCases {
            let entry = NSMenuItem(title: style.label,
                                   action: #selector(pickCorners(_:)), keyEquivalent: "")
            entry.image = ThemeSwatch.corners(style, theme: ThemeStore.theme)
            entry.target = self
            entry.representedObject = style.rawValue
            entry.state = (ThemeStore.corners == style) ? .on : .off
            submenu.addItem(entry)
        }

        return submenu
    }

    @objc private func pickTheme(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        ThemeStore.theme = Theme.named(id)
        applyAppearance()
    }

    @objc private func pickCorners(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = CornerStyle(rawValue: raw) else { return }
        ThemeStore.corners = style
        applyAppearance()
    }

    /// Re-ticks the submenu and pushes the change to a wheel that may be open.
    private func applyAppearance() {
        appearanceItem?.submenu = buildAppearanceMenu()
        wheel.refreshTheme()
        toast.show("\(ThemeStore.theme.label) · \(ThemeStore.corners.label.lowercased())")
    }

    // MARK: - Shelf

    /// What ffmpeg buys, and the one command that installs it.
    ///
    /// Myosotis never runs it itself: installing software on someone's machine is
    /// their call, not the app's. The command goes to the clipboard and the
    /// Terminal is opened for them to paste it.
    @objc private func explainFFmpeg() {
        let command = "brew install ffmpeg"
        let alert = NSAlert()
        alert.messageText = L("ffmpeg is not installed")
        alert.informativeText = L("Without it: no WEBP, no VP9, no AV1, no Opus, no fades, no denoise. macOS reads WebP but cannot write it, so this is not a system codec you can turn on — ffmpeg is the only way.\n\nOne command installs it:\n\n    %@\n\nThen quit and reopen Myosotis: this line will read « ffmpeg: ready ».", command)
        alert.addButton(withTitle: L("Copy and open Terminal"))
        alert.addButton(withTitle: L("Copy the command"))
        alert.addButton(withTitle: L("Cancel"))

        let answer = alert.runModal()
        guard answer == .alertFirstButtonReturn || answer == .alertSecondButtonReturn
        else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        guard answer == .alertFirstButtonReturn else {
            toast.show(L("Command copied"))
            return
        }
        guard let terminal = NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            toast.show(L("Terminal: not found"))
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: terminal, configuration: configuration)
        toast.show(L("Command copied — paste it in the Terminal"))
    }

    @objc private func clickUpdate() { updates.clicked() }

    @objc private func showHelp() { help.show() }

    @objc private func toggleShelf() { shelf.toggle() }

    /// Une case à trois états, parce que macOS en a trois.
    ///
    /// Coché, décoché, et « enregistré, j'attends que tu l'autorises ». Ce
    /// dernier prend le tiret (`.mixed`) : il dit exactement ce qui se passe,
    /// là où un décoché ferait croire que le clic n'a pas marché.
    private func refreshLoginItem() {
        loginItem?.state = LoginItem.isOn ? .on
            : (LoginItem.waitsForApproval ? .mixed : .off)
    }

    @objc private func toggleLoginItem() {
        // S'il attend une autorisation, re-cliquer n'y changerait rien : la
        // seule chose utile est d'emmener l'utilisateur là où il peut la
        // donner.
        if LoginItem.waitsForApproval {
            LoginItem.openSystemSettings()
            toast.show(L("Tick Myosotis in the list macOS just opened"), sticky: true)
            return
        }
        if let problem = LoginItem.set(!LoginItem.isOn) {
            toast.show(problem, sticky: true)
        }
        refreshLoginItem()
    }

    private func buildTabSideMenu() -> NSMenu {
        let submenu = NSMenu()
        let names: [(ShelfStore.Side, String)] = [
            (.left, L("Left edge")), (.right, L("Right edge")), (.hidden, L("Hidden")),
        ]
        for (side, name) in names {
            let entry = NSMenuItem(title: name, action: #selector(pickTabSide(_:)),
                                   keyEquivalent: "")
            entry.target = self
            entry.representedObject = side.rawValue
            entry.state = ShelfStore.tabSide == side ? .on : .off
            submenu.addItem(entry)
        }
        return submenu
    }

    @objc private func pickTabSide(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let side = ShelfStore.Side(rawValue: raw) else { return }
        ShelfStore.tabSide = side
        tabSideItem?.submenu = buildTabSideMenu()
    }

    @objc private func toggleShake() {
        ShelfStore.shakeToShelve.toggle()
        shakeItem?.state = ShelfStore.shakeToShelve ? .on : .off
    }

    @objc private func toggleShelfAutoOpen() {
        ShelfStore.autoOpen.toggle()
        autoOpenItem?.state = ShelfStore.autoOpen ? .on : .off
    }

    /// The shelf hands the file over, or hands a copy over. Said out loud in
    /// the menu because the two look identical until the original is gone.
    @objc private func toggleShelfDragMoves() {
        ShelfStore.dragMoves.toggle()
        dragMovesItem?.state = ShelfStore.dragMoves ? .on : .off
    }

    // MARK: - Recipes

    private func buildRecipesItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Recipes"), action: nil, keyEquivalent: "")
        item.submenu = buildRecipesMenu()
        recipesItem = item
        return item
    }

    private func buildRecipesMenu() -> NSMenu {
        let submenu = NSMenu()

        let save = NSMenuItem(title: L("Save the last action…"),
                              action: #selector(saveRecipe), keyEquivalent: "")
        save.target = self
        // Nothing to save until a petal has been fired at least once.
        save.isEnabled = LastActions.stored != nil
        submenu.addItem(save)

        let recipes = Recipes.all
        guard !recipes.isEmpty else {
            submenu.addItem(.separator())
            let note = NSMenuItem(title: L("No recipe"), action: nil, keyEquivalent: "")
            note.isEnabled = false
            submenu.addItem(note)
            return submenu
        }

        submenu.addItem(.separator())
        for recipe in recipes {
            let entry = NSMenuItem(title: "\(recipe.name) — \(recipe.summary)",
                                   action: #selector(forgetRecipe(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = recipe.id.uuidString
            // A recipe whose ring has moved under it cannot fire any more.
            if recipe.petal == nil {
                entry.title = L("%@ — out of date", recipe.name)
            }
            entry.toolTip = L("Delete this recipe")
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        let hint = NSMenuItem(title: L("Clicking a recipe deletes it"),
                              action: nil, keyEquivalent: "")
        hint.isEnabled = false
        submenu.addItem(hint)
        return submenu
    }

    @objc private func saveRecipe() {
        guard let record = LastActions.stored else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Save a recipe")
        alert.informativeText = L("The last action: %@.", record.label)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = record.label
        alert.accessoryView = field
        alert.addButton(withTitle: L("Save"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let recipe = Recipes.fromLastAction(named: field.stringValue) else {
            toast.show(L("This action can no longer be saved"))
            return
        }
        Recipes.add(recipe)
        autoOpenItem?.state = ShelfStore.autoOpen ? .on : .off
        recipesItem?.submenu = buildRecipesMenu()
        watchItem?.submenu = buildWatchMenu()
        toast.show(L("Recipe « %@ » saved", recipe.name))
    }

    @objc private func forgetRecipe(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let id = UUID(uuidString: raw),
              let recipe = Recipes.named(id) else { return }
        Recipes.remove(id)
        folders.reload()
        recipesItem?.submenu = buildRecipesMenu()
        watchItem?.submenu = buildWatchMenu()
        toast.show(L("Recipe « %@ » deleted", recipe.name))
    }

    // MARK: - Watched folders

    private func buildWatchItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Watched folders"), action: nil, keyEquivalent: "")
        item.submenu = buildWatchMenu()
        watchItem = item
        return item
    }

    private func buildWatchMenu() -> NSMenu {
        let submenu = NSMenu()
        let recipes = Recipes.all.filter { $0.petal != nil }

        if recipes.isEmpty {
            let note = NSMenuItem(title: L("A recipe is needed first"),
                                  action: nil, keyEquivalent: "")
            note.isEnabled = false
            submenu.addItem(note)
        } else {
            let add = NSMenuItem(title: L("Watch a folder…"), action: nil,
                                 keyEquivalent: "")
            let pick = NSMenu()
            for recipe in recipes {
                let entry = NSMenuItem(title: L("with « %@ »", recipe.name),
                                       action: #selector(watchFolder(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = recipe.id.uuidString
                pick.addItem(entry)
            }
            add.submenu = pick
            submenu.addItem(add)
        }

        let folders = WatchedFolders.all
        if !folders.isEmpty {
            submenu.addItem(.separator())
            for folder in folders {
                let name = Recipes.named(folder.recipeID)?.name ?? L("recipe gone")
                let entry = NSMenuItem(title: "\(folder.name) → \(name)",
                                       action: #selector(unwatchFolder(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = folder.id.uuidString
                if !folder.exists { entry.title = L("%@ — not found", folder.name) }
                entry.toolTip = L("Stop watching")
                submenu.addItem(entry)
            }
            submenu.addItem(.separator())
            let note = NSMenuItem(
                title: L("Results go to %@/ · click to stop", convertedFolderName),
                action: nil, keyEquivalent: "")
            note.isEnabled = false
            submenu.addItem(note)
        }
        return submenu
    }

    @objc private func watchFolder(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let id = UUID(uuidString: raw),
              let recipe = Recipes.named(id) else { return }

        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("Watch")
        panel.message = L("Everything arriving in this folder will get « %@ ».", recipe.name)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        WatchedFolders.add(WatchedFolder(path: url.standardizedFileURL.path, recipeID: id))
        folders.reload()
        watchItem?.submenu = buildWatchMenu()
        toast.show(L("%@ watched · %@", url.lastPathComponent, recipe.name))
    }

    @objc private func unwatchFolder(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let id = UUID(uuidString: raw) else { return }
        let name = WatchedFolders.all.first { $0.id == id }?.name ?? L("folder")
        WatchedFolders.remove(id)
        folders.reload()
        watchItem?.submenu = buildWatchMenu()
        toast.show(L("%@ is no longer watched", name))
    }

    @objc private func openAccessibilitySettings() {
        DragMonitor.requestAccessibilityPermission()
        let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Permission

    private func startOrAskForPermission() {
        if monitor.start() {
            refreshState()
            logState("started")
            return
        }
        logState("refused")
        DragMonitor.requestAccessibilityPermission()
        toast.show(L("Myosotis needs Accessibility access"), sticky: true)
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            // A scheduled Timer fires on the main run loop, which the compiler
            // cannot see; without this it reads every line below as a hop.
            MainActor.assumeIsolated {
                guard let self else { return }
                guard DragMonitor.hasAccessibilityPermission(), self.monitor.start() else { return }
                timer.invalidate()
                self.permissionTimer = nil
                self.refreshState()
                self.logState("started-late")
                self.toast.show(L("Myosotis is ready"))
            }
        }
    }

    // MARK: - Wiring

    private func wireMonitor() {
        monitor.onOpen = { [weak self] point, urls, ring in
            self?.shelfTab.wheelOpened()
            self?.wheel.show(at: point, urls: urls, ring: ring)
        }
        monitor.onFileDrag = { [weak self] active in
            self?.shelfTab.fileDrag(active)
        }
        monitor.onShake = { [weak self] point in
            self?.shelfTab.shaken(at: point)
        }
        monitor.onMove = { [weak self] point in
            self?.wheel.update(at: point)
        }
        monitor.onRingChange = { [weak self] ring in
            self?.wheel.change(ring: ring)
        }
        monitor.onCancel = { [weak self] in
            self?.wheel.hide()
        }
        monitor.onCommit = { [weak self] point in
            guard let self else { return }
            let selection = self.wheel.selection
            guard let petal = self.wheel.commit(at: point) else { return }
            self.fire(petal, on: selection)
        }
        monitor.onKey = { [weak self] key in
            guard let self else { return }
            guard key == .commit else {
                self.wheel.handle(key: key)
                return
            }
            let selection = self.wheel.selection
            guard let petal = self.wheel.commitSelection() else {
                self.wheel.hide()
                return
            }
            self.fire(petal, on: selection)
        }
    }

    private func fire(_ petal: Petal, on selection: Selection) {
        let urls = selection.targets(for: petal)
        guard !urls.isEmpty else { return }
        let aside = petal.action.takesWholeSelection ? 0 : selection.leftAside
        toast.show("\(petal.label)…", sticky: true)
        Converter.perform(
            petal,
            on: urls,
            report: { [weak self] text in self?.toast.show(text, sticky: true) },
            completion: { [weak self] outcome in
                // Said, not hidden: the other kinds were dragged too.
                self?.toast.show(outcome.message
                    + (aside > 0 ? " · " + L("%d left aside", aside) : ""))
            }
        )
    }
}

extension AppController: NSMenuDelegate {
    /// Opening the menu re-tests the permission, so its line is never stale and a
    /// grant made while Myosotis is running takes effect without a relaunch.
    func menuWillOpen(_ menu: NSMenu) {
        if !monitor.isRunning {
            _ = monitor.start()
            logState("menu-retry")
        }
        refreshState()
        // These three change from outside the menu -- a petal fills the shelf,
        // a conversion becomes the last action -- so they are rebuilt on open
        // rather than kept in sync from everywhere.
        let count = ShelfStore.count
        shelfItem?.title = count == 0
            ? L("Shelf")
            : L("Shelf — %d file(s)", count)
        recipesItem?.submenu = buildRecipesMenu()
        watchItem?.submenu = buildWatchMenu()
        // These two lived in toggleShelfAutoOpen, where they ran only if the
        // user happened to flip that setting -- so the line kept saying
        // « Check for updates… » however long a release had been waiting.
        updates.checkIfStale()
        updateItem?.title = updates.menuTitle
        // Celle-ci surtout : Réglages Système peut l'éteindre sans nous le
        // dire, donc on la redemande au système à chaque ouverture du menu.
        refreshLoginItem()
    }
}
