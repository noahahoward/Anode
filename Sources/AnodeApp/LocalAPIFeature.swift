import AppKit
import PowerKit

// ── Programs & Claude (Beta Features) ───────────────────────────────────────
//
// What the local API lets the person decide: whether programs may change charge and Keep Awake settings (off), whether the web
// address for developers is open (off), and the two ways to reach it by hand: the `anode` command and the line that gives Claude
// the same tools. Reading is not a choice here, and the first sentence says so.
//
// Everything shown is read back from the settings and the runtime each time (`refresh`).

final class LocalAPIFeature: BetaFeature {

    let title = "Programs & Claude"
    let summary = "Lets programs on this Mac, and Claude, ask Anode for its readings: the battery and the time left, the charger's "
                + "watts, CPU, GPU, memory, temperatures, which apps use the most power, and its settings. Nothing leaves the "
                + "Mac, and a program can only change what is ticked below."
    var layoutChanged: (() -> Void)?

    static let readingText = "Whenever Anode is running, programs on this account can read its readings and settings through a "
        + "private file only you can open. Nothing is sent anywhere, and nothing here asks for an administrator password."
    static let webNote = "Opens a web address on this Mac only (127.0.0.1), for developers. Every request needs the key below, "
        + "and a web page in your browser is refused even with it."
    static let commandNote = "Adds a link named anode in ~/.local/bin to the command inside Anode. It needs no password, and "
        + "Uninstall removes it."
    static let claudeNote = "To give Claude Code these as tools, run this once in Terminal:"
    static let pathText = "~/.local/bin is not in your PATH, so the command may not be found by name. Add it to your shell's PATH, or run it by its full path."

    private let settings: Settings
    private let runtime: () -> LocalAPIRuntime?
    private let home: String
    private let bundleCommand: String
    private let sandboxed: Bool
    private let copy: (String, _ concealed: Bool) -> Void
    private let path: () -> String
    private var tokens: [AnyObject] = []

    // Internal, so the tests can drive them as a click would.
    let readingLabel = BetaFeaturesWindowController.wrapping(LocalAPIFeature.readingText, color: .secondaryLabelColor)
    let socketStatusLabel = BetaFeaturesWindowController.wrapping("", color: .secondaryLabelColor)
    let changesCheckbox = NSButton(checkboxWithTitle: "Let other programs change charge and Keep Awake settings", target: nil, action: nil)
    let changesNote = BetaFeaturesWindowController.wrapping(
        "The charge limit, Charge to Full, Soft Drain, Ready By and Never Sleep. Never Always Stay Awake, fans or settings.",
        color: .secondaryLabelColor)
    let webCheckbox = NSButton(checkboxWithTitle: "Web address for developers", target: nil, action: nil)
    let webNoteLabel = BetaFeaturesWindowController.wrapping(LocalAPIFeature.webNote, color: .secondaryLabelColor)
    let webStatusLabel = BetaFeaturesWindowController.wrapping("", color: .secondaryLabelColor)
    let copyKeyButton = NSButton(title: "Copy Key", target: nil, action: nil)
    let newKeyButton = NSButton(title: "New Key", target: nil, action: nil)
    let commandNoteLabel = BetaFeaturesWindowController.wrapping(LocalAPIFeature.commandNote, color: .secondaryLabelColor)
    let commandButton = NSButton(title: "Add the anode Command", target: nil, action: nil)
    let commandStatusLabel = BetaFeaturesWindowController.wrapping("", color: .secondaryLabelColor)
    let claudeNoteLabel = BetaFeaturesWindowController.wrapping(LocalAPIFeature.claudeNote, color: .secondaryLabelColor)
    let claudeLine = BetaFeaturesWindowController.wrapping("", color: .labelColor)
    let copyClaudeButton = NSButton(title: "Copy", target: nil, action: nil)

    init(settings: Settings = .shared,
         runtime: @escaping () -> LocalAPIRuntime? = { LocalAPIRuntime.current },
         home: String = NSHomeDirectory(),
         bundleCommand: String = LocalAPICommandLink.bundleCommand(bundlePath: Bundle.main.bundlePath),
         sandboxed: Bool = AppSandbox.isOn,
         path: @escaping () -> String = { ProcessInfo.processInfo.environment["PATH"] ?? "" },
         copy: @escaping (String, Bool) -> Void = LocalAPIFeature.copyToPasteboard) {
        self.settings = settings
        self.runtime = runtime
        self.home = home
        self.bundleCommand = bundleCommand
        self.sandboxed = sandboxed
        self.path = path
        self.copy = copy
        for key in [Settings.Key.localAPIChangesAllowed, Settings.Key.localAPIWebEnabled] {
            tokens.append(settings.observe(key) { [weak self] in self?.refresh() })
        }
        runtime()?.onChange = { [weak self] in self?.refresh() }
    }

    /// The pasteboard, with the marker clipboard tools honour for a secret: the key is not kept in a clipboard history.
    static func copyToPasteboard(_ text: String, concealed: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        if concealed { pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
    }

    /// The line to give Claude Code, with the command's own path quoted.
    var claudeCommandLine: String { "claude mcp add anode -- \"\(bundleCommand)\" mcp" }

    // ── View ────────────────────────────────────────────────────────────────

    func makeView() -> NSView {
        changesCheckbox.target = self
        changesCheckbox.action = #selector(changesToggled)
        webCheckbox.target = self
        webCheckbox.action = #selector(webToggled)
        for (button, action) in [(copyKeyButton, #selector(copyKey)), (newKeyButton, #selector(newKey)),
                                 (commandButton, #selector(commandPressed)), (copyClaudeButton, #selector(copyClaude))] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.controlSize = .small
        }
        claudeLine.isSelectable = true
        let keyRow = NSStackView(views: [copyKeyButton, newKeyButton])
        keyRow.spacing = 8
        let column = NSStackView(views: [readingLabel, socketStatusLabel, changesCheckbox, changesNote, webCheckbox, webNoteLabel,
                                         webStatusLabel, keyRow, commandNoteLabel, commandButton, commandStatusLabel,
                                         claudeNoteLabel, claudeLine, copyClaudeButton])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        refresh()
        return column
    }

    @objc private func changesToggled() {
        settings.localAPIChangesAllowed = changesCheckbox.state == .on
        refresh()
    }

    @objc private func webToggled() {
        settings.localAPIWebEnabled = webCheckbox.state == .on   // the runtime follows it
        refresh()
    }

    @objc private func copyKey() {
        if let key = runtime()?.webKey { copy(key, true) }
    }

    @objc private func newKey() {
        _ = runtime()?.replaceKey()
        refresh()
    }

    @objc private func commandPressed() {
        guard !sandboxed else { return }
        switch LocalAPICommandLink.state(home: home, bundleCommand: bundleCommand) {
        case .added: LocalAPICommandLink.remove(home: home, bundleCommand: bundleCommand)
        case .notAdded: _ = LocalAPICommandLink.add(home: home, bundleCommand: bundleCommand)
        case .somethingElseIsThere: break
        }
        refresh()
    }

    @objc private func copyClaude() { copy(claudeCommandLine, false) }

    // ── What is shown ───────────────────────────────────────────────────────

    func refresh() {
        // The section is built before the runtime exists, so the runtime is hooked up the first time it is there to be: without
        // this the status lines would not follow it when the web address starts or fails.
        if let r = runtime(), r.onChange == nil { r.onChange = { [weak self] in self?.refresh() } }
        changesCheckbox.state = settings.localAPIChangesAllowed ? .on : .off
        webCheckbox.state = settings.localAPIWebEnabled ? .on : .off

        if sandboxed {
            socketStatusLabel.stringValue = "This is the test copy of Anode: it opens no socket and no web address."
        } else {
            switch runtime()?.socketStatus ?? .off {
            case .running: socketStatusLabel.stringValue = "Ready: \(LocalAPI.socketPath(support: "~/Library/Application Support/Anode"))"
            case .failed(let why): socketStatusLabel.stringValue = "Not available: \(why)."
            case .off: socketStatusLabel.stringValue = "Not running."
            }
        }

        let web = runtime()?.webStatus ?? .off
        switch web {
        case .running: webStatusLabel.stringValue = "Open at \(runtime()?.webAddress ?? "") — send the key as Authorization: Bearer <key>."
        case .failed(let why): webStatusLabel.stringValue = "Not open: \(why)."
        case .off: webStatusLabel.stringValue = settings.localAPIWebEnabled ? "Starting…" : "Closed."
        }
        copyKeyButton.isEnabled = web == .running
        newKeyButton.isEnabled = web == .running

        switch LocalAPICommandLink.state(home: home, bundleCommand: bundleCommand) {
        case .notAdded:
            commandButton.title = "Add the anode Command"
            commandStatusLabel.stringValue = ""
            commandButton.isEnabled = !sandboxed
        case .added:
            commandButton.title = "Remove the anode Command"
            commandStatusLabel.stringValue = LocalAPICommandLink.isOnPath(home: home, path: path()) ? "Added." : Self.pathText
            commandButton.isEnabled = !sandboxed
        case .somethingElseIsThere(let what):
            commandButton.title = "Add the anode Command"
            commandStatusLabel.stringValue = "Not added: ~/.local/bin/anode already exists (\(what)), and Anode leaves it alone."
            commandButton.isEnabled = false
        }
        claudeLine.stringValue = claudeCommandLine
        layoutChanged?()
    }
}
