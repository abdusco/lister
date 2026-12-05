import AppKit
import CryptoKit
import JavaScriptCore
import ListerCore

/// A command a script registered with `lister.commands.register`.
struct ScriptCommandDefinition {
    let id: String
    let title: String
    let run: JSValue
}

/// A toolbar button handler registered by `lister.toolbar.on`.
struct ScriptToolbarDefinition {
    let id: String
    let run: JSValue
}

/// The person's scripts, from `~/Library/Application Support/Lister/Scripts`.
///
/// Each `.js` file runs once, in its own engine, when scripts are loaded. The
/// commands it registers go into the Scripts menu, and from there into the
/// command palette and Settings → Hotkeys, which are both built from the menu.
///
/// Scripts run with the person's own permissions, so a script only runs after
/// it has been allowed, and has to be allowed again whenever it changes.
final class ScriptLibrary: NSObject {
    static let shared = ScriptLibrary()

    static let defaultFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Lister/Scripts", isDirectory: true)
    /// Set by self-tests and `--write-script-types`; wins over the setting.
    static var folderOverride: URL?

    static var folder: URL {
        get {
            folderOverride ?? Preferences.shared.scriptsFolder.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? defaultFolder
        }
        set { folderOverride = newValue }
    }

    private let watcher = DirectoryWatcher()
    private(set) var hasLoaded = false
    /// The .js files as last loaded, so writing lister.d.ts or a stray
    /// change elsewhere in the folder does not cause a reload.
    private var loadedSignature: [String] = []

    struct Command {
        let id: String
        let title: String
        let file: URL
        let run: JSValue
        let engine: ScriptEngine
    }

    private(set) var commands: [Command] = []
    /// Every loaded script's engine, kept alive so its event listeners keep running.
    private var engines: [ScriptEngine] = []
    /// Why scripts did not load, one line each.
    private(set) var problems: [String] = []
    /// Scripts not allowed this session, by hash, so a reload does not ask again.
    private var declined: Set<String> = []
    private weak var current: MainWindowController?

    // MARK: - Loading

    /// Runs every script in the folder and rebuilds the Scripts menu.
    func load() {
        commands = []
        engines = []
        problems = []
        ToolbarRegistry.shared.clearScriptBindings()
        var columns: [ScriptColumns.Column] = []
        let manager = FileManager.default
        try? manager.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        Self.writeTypes()
        let files = Self.scriptFiles()
        loadedSignature = Self.signature(of: files)
        hasLoaded = true
        updateWatcher()

        for file in files {
            guard let data = try? Data(contentsOf: file), let source = String(data: data, encoding: .utf8) else {
                problem(file, "could not be read")
                continue
            }
            guard isAllowed(file, hash: Self.hash(data)) else {
                problem(file, "not allowed to run")
                continue
            }
            let engine = ScriptEngine(name: "Lister — \(file.lastPathComponent)") { [weak self] in self?.currentController }
            var registered: [ScriptCommandDefinition] = []
            var addedColumns: [ScriptColumnDefinition] = []
            var toolbarHandlers: [ScriptToolbarDefinition] = []
            engine.onRegister = { registered.append($0) }
            engine.onAddColumn = { addedColumns.append($0) }
            engine.onAddToolbar = { toolbarHandlers.append($0) }
            engine.onLog = { DebugLog.shared.info("Script", "\(file.lastPathComponent): \($0)") }
            let outcome = engine.runToCompletion(source, name: file.lastPathComponent, sourceURL: file,
                                                 timeout: Preferences.shared.scriptDebugging ? 600 : 5)
            if let error = outcome.error {
                problem(file, error)
                continue
            }
            engines.append(engine)
            for definition in addedColumns {
                let identifier = ScriptColumns.prefix + definition.id
                if columns.contains(where: { $0.identifier == identifier }) {
                    problem(file, "column id \(definition.id) is already used")
                    continue
                }
                columns.append(ScriptColumns.Column(identifier: identifier, title: definition.title, width: definition.width,
                                                    alignment: definition.alignment, value: definition.value, engine: engine))
            }
            for definition in registered {
                if commands.contains(where: { $0.id == definition.id }) {
                    problem(file, "command id \(definition.id) is already used")
                    continue
                }
                commands.append(Command(id: definition.id, title: definition.title, file: file,
                                        run: definition.run, engine: engine))
            }
            for definition in toolbarHandlers {
                if let failure = ToolbarRegistry.shared.bind(id: definition.id, run: definition.run, engine: engine) {
                    problem(file, failure)
                }
            }
        }
        ScriptColumns.shared.replaceAll(columns)
        DebugLog.shared.info("Script", "Loaded \(commands.count) command\(commands.count == 1 ? "" : "s") from \(files.count) script\(files.count == 1 ? "" : "s")")
        installMenu()
    }

    static func scriptFiles() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "js" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func signature(of files: [URL]) -> [String] {
        files.map { file in
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(file.lastPathComponent)|\(values?.fileSize ?? -1)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }
    }

    /// Watches the folder while automatic reloading is on, once scripts have loaded.
    func updateWatcher() {
        guard hasLoaded, Preferences.shared.scriptsReloadAutomatically else { watcher.stop(); return }
        watcher.onChange = { [weak self] _, _, _ in self?.folderChanged() }
        watcher.watch(Self.folder)
    }

    private var reloadPending = false

    private func folderChanged() {
        guard !reloadPending else { return }
        reloadPending = true
        // Editors save in several steps; wait for them to settle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.reloadPending = false
            guard Self.signature(of: Self.scriptFiles()) != self.loadedSignature else { return }
            DebugLog.shared.info("Script", "Scripts changed; reloading")
            self.load()
        }
    }

    /// Keeps `lister.d.ts` current for editors, and adds a `jsconfig.json`
    /// unless the person already has one.
    static func writeTypes() {
        let types = folder.appendingPathComponent(ScriptTypes.fileName)
        if (try? String(contentsOf: types, encoding: .utf8)) != ScriptTypes.declarations {
            try? ScriptTypes.declarations.write(to: types, atomically: true, encoding: .utf8)
        }
        let config = folder.appendingPathComponent(ScriptTypes.configName)
        if !FileManager.default.fileExists(atPath: config.path) {
            try? ScriptTypes.config.write(to: config, atomically: true, encoding: .utf8)
        }
        let agents = folder.appendingPathComponent(ScriptTypes.agentsName)
        if !FileManager.default.fileExists(atPath: agents.path) {
            try? ScriptTypes.agentsGuide.write(to: agents, atomically: true, encoding: .utf8)
        }
    }

    private func problem(_ file: URL, _ message: String) {
        problems.append("\(file.lastPathComponent): \(message)")
        DebugLog.shared.error("Script", "\(file.lastPathComponent): \(message)")
    }

    private func isAllowed(_ file: URL, hash: String) -> Bool {
        let key = file.standardizedFileURL.path
        if Preferences.shared.trustedScripts[key] == hash { return true }
        if declined.contains(hash) { return false }
        let alert = NSAlert()
        alert.messageText = "Allow the script “\(file.lastPathComponent)” to run?"
        alert.informativeText = Preferences.shared.trustedScripts[key] == nil
            ? "Scripts run with your permissions and can change or delete your files. Only allow scripts you trust."
            : "This script has changed since you allowed it. Scripts run with your permissions and can change or delete your files."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Don’t Allow")
        guard Interaction.confirm(alert) else {
            declined.insert(hash)
            return false
        }
        Preferences.shared.trustedScripts[key] = hash
        return true
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Running

    private var currentController: MainWindowController? {
        current ?? (NSApp.keyWindow?.windowController as? MainWindowController)
            ?? NSApp.windows.lazy.compactMap { $0.windowController as? MainWindowController }.first
    }

    /// Runs a command against a window. Errors go to the Debug Log and, when
    /// someone is there to see it, an alert.
    func run(_ id: String, in controller: MainWindowController) {
        guard let command = commands.first(where: { $0.id == id }) else { return }
        current = controller
        command.engine.invoke(command.run) { error in
            guard let error else { return }
            Self.reportFailure(title: command.title, error: error)
        }
    }

    /// Runs the handler behind a custom toolbar button. The handler sees which
    /// pane was active when the button was clicked.
    func runToolbar(_ id: String, in controller: MainWindowController) {
        guard let binding = ToolbarRegistry.shared.binding(for: id),
              let definition = ToolbarRegistry.shared.definition(for: id) else { return }
        current = controller
        let pane = controller.allPanes().firstIndex { $0 === controller.activePaneRef } ?? 0
        binding.engine.invoke(binding.run, arguments: [["id": id, "pane": pane]]) { error in
            guard let error else { return }
            Self.reportFailure(title: definition.displayTitle, error: error)
        }
    }

    private static func reportFailure(title: String, error: String) {
        DebugLog.shared.error("Script", "\(title): \(error)")
        guard Interaction.automaticAnswer == nil else { return }
        let alert = NSAlert()
        alert.messageText = "“\(title)” failed"
        alert.informativeText = error
        alert.runModal()
    }

    // MARK: - Menu

    static let menuTitle = "Scripts"
    static let parentMenuTitle = "Tools"

    /// Puts the Scripts submenu in the Tools menu, or refreshes it, and rebuilds the
    /// hotkey list so script commands can be given keys.
    func installMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }
        let menu = NSMenu(title: Self.menuTitle)
        for command in commands.sorted(by: { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
            let item = NSMenuItem(title: command.title, action: #selector(FileCommandActions.runScriptCommand(_:)), keyEquivalent: "")
            item.representedObject = command.id
            item.toolTip = command.file.lastPathComponent
            menu.addItem(item)
        }
        if !commands.isEmpty { menu.addItem(.separator()) }
        let open = NSMenuItem(title: "Open Scripts Folder", action: #selector(openFolder(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let reload = NSMenuItem(title: "Reload Scripts", action: #selector(reload(_:)), keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)

        let tools = mainMenu.items.first { $0.submenu?.title == Self.parentMenuTitle }?.submenu ?? mainMenu
        if let existing = tools.items.first(where: { $0.submenu?.title == Self.menuTitle }) {
            existing.submenu = menu
        } else {
            let item = NSMenuItem(title: Self.menuTitle, action: nil, keyEquivalent: "")
            item.submenu = menu
            // Next to Run Function, the other way into scripting.
            let runFunction = tools.items.firstIndex { $0.action == #selector(FileCommandActions.runFunction(_:)) }
            tools.insertItem(item, at: runFunction.map { $0 + 1 } ?? tools.items.count)
        }
        HotkeyRegistry.shared.build(from: mainMenu)
    }

    /// Lists every script menu item, wherever the Scripts submenu sits.
    static func scriptsMenu() -> NSMenu? {
        NSApp.mainMenu?.items.first { $0.submenu?.title == parentMenuTitle }?.submenu?
            .items.first { $0.submenu?.title == menuTitle }?.submenu
    }

    @objc func openFolder(_ sender: Any?) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.folder)
    }

    @objc func reload(_ sender: Any?) {
        load()
    }
}
