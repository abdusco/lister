import AppKit
import ListerCore

/// Settings → Scripts.
final class ScriptSettingsViewController: NSViewController {
    let folderPath = NSPathControl()
    let chooseButton = NSButton(title: "Choose…", target: nil, action: nil)
    let resetButton = NSButton(title: "Use Default", target: nil, action: nil)
    let loadAtStartup = NSButton(checkboxWithTitle: "Load scripts when Lister starts", target: nil, action: nil)
    let reloadAutomatically = NSButton(checkboxWithTitle: "Reload when scripts change", target: nil, action: nil)
    let runPrograms = NSButton(checkboxWithTitle: "Allow scripts to run programs", target: nil, action: nil)
    let network = NSButton(checkboxWithTitle: "Allow scripts to use the network", target: nil, action: nil)
    let debugging = NSButton(checkboxWithTitle: "Allow debugging in Safari", target: nil, action: nil)

    override func loadView() {
        folderPath.pathStyle = .standard
        folderPath.isEditable = false
        folderPath.setAccessibilityLabel("Scripts folder")
        folderPath.translatesAutoresizingMaskIntoConstraints = false
        folderPath.widthAnchor.constraint(equalToConstant: 300).isActive = true
        for (button, action) in [(chooseButton, #selector(chooseFolder)), (resetButton, #selector(resetFolder)),
                                 (loadAtStartup, #selector(apply)), (reloadAutomatically, #selector(apply)),
                                 (runPrograms, #selector(apply)), (network, #selector(apply)), (debugging, #selector(toggleDebugging))] {
            button.target = self
            button.action = action
        }
        let folderRow = NSStackView(views: [folderPath, chooseButton, resetButton])
        folderRow.orientation = .horizontal
        folderRow.alignment = .centerY
        folderRow.spacing = 8

        let size = NSSize(width: 560, height: 530)
        view = SettingsLayout.page([
            SettingsLayout.header("Scripts Folder"), folderRow,
            SettingsLayout.note("Every .js file here is loaded. Lister adds lister.d.ts, jsconfig.json and AGENTS.md for editors. Changing the folder reloads scripts."),
            SettingsLayout.header("Loading"), loadAtStartup, reloadAutomatically,
            SettingsLayout.note("Without loading at startup, scripts load when you choose Tools → Scripts → Reload Scripts. Automatic reloading watches the folder and reloads after a script is saved; changed scripts still have to be allowed."),
            SettingsLayout.header("Permissions"), runPrograms,
            SettingsLayout.note("Lets lister.exec and lister.execSync start other programs, with your access to files and the network."),
            network,
            SettingsLayout.note("Lets lister.http send web requests."),
            SettingsLayout.header("Debugging"), debugging,
            SettingsLayout.note("Scripts appear in Safari's Develop menu under this Mac, with breakpoints and a console. The 10-second limit on busy scripts is off while this is on. Reloads scripts."),
        ], size: size)
        preferredContentSize = size
        reload()
    }

    override func viewWillAppear() { reload() }

    func reload() {
        let preferences = Preferences.shared
        folderPath.url = ScriptLibrary.folder
        resetButton.isEnabled = preferences.scriptsFolder != nil
        loadAtStartup.state = preferences.scriptsLoadAtStartup ? .on : .off
        reloadAutomatically.state = preferences.scriptsReloadAutomatically ? .on : .off
        runPrograms.state = preferences.scriptsRunPrograms ? .on : .off
        network.state = preferences.scriptsAllowNetwork ? .on : .off
        debugging.state = preferences.scriptDebugging ? .on : .off
    }

    @objc func apply() {
        let preferences = Preferences.shared
        preferences.scriptsLoadAtStartup = loadAtStartup.state == .on
        preferences.scriptsReloadAutomatically = reloadAutomatically.state == .on
        preferences.scriptsRunPrograms = runPrograms.state == .on
        preferences.scriptsAllowNetwork = network.state == .on
        ScriptLibrary.shared.updateWatcher()
    }

    @objc private func toggleDebugging() {
        Preferences.shared.scriptDebugging = debugging.state == .on
        ScriptLibrary.shared.load()
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = ScriptLibrary.folder
        panel.prompt = "Use Folder"
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setFolder(url.path)
        }
    }

    @objc private func resetFolder() { setFolder(nil) }

    func setFolder(_ path: String?) {
        Preferences.shared.scriptsFolder = path
        ScriptLibrary.shared.load()
        reload()
    }
}
