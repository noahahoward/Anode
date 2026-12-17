import AppKit
import PowerKit

/// Beta Features section: the taskbar (see `TaskbarRuntime`).
final class TaskbarFeature: BetaFeature {

    let title = "Taskbar"
    let summary = "A thin bar along the bottom of the screen in place of the Dock: your apps, minimized windows and the "
                + "Trash, a Search button, and an eye that shows the apps you hid after Touch ID or your password."
    var layoutChanged: (() -> Void)?

    private let settings: Settings
    private let accessibility: () -> Bool
    private var tokens: [AnyObject] = []

    // Internal, so the tests can drive them as a click would.
    let enableCheckbox = NSButton(checkboxWithTitle: "Show the taskbar", target: nil, action: nil)
    let styleCaption = NSTextField(labelWithString: "Look")
    let stylePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let alignmentCaption = NSTextField(labelWithString: "Apps sit")
    let alignmentPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let sizeCaption = NSTextField(labelWithString: "Bar size")
    let sizeSlider = NSSlider(value: 28, minValue: Double(Settings.taskbarSizeRange.lowerBound),
                              maxValue: Double(Settings.taskbarSizeRange.upperBound), target: nil, action: nil)
    let sizeValue = NSTextField(labelWithString: "")
    let keepAboveCheckbox = NSButton(checkboxWithTitle: "Keep windows above the bar", target: nil, action: nil)
    let hiddenCaption = NSTextField(labelWithString: "Hidden from the bar")
    let hiddenStack = NSStackView()
    let note = BetaFeaturesWindowController.wrapping(
        "While the bar is on, the real Dock is hidden and never comes up (so none of its pop-up labels show behind the bar), and Anode puts your own Dock "
        + "settings back when it quits or when you turn this off. The slider sets the bar's height; the icons scale with it. "
        + "The bar is on the main display. Drag an app onto the eye to hide it from the bar, or right-click it and choose Hide from the bar.",
        color: .secondaryLabelColor)
    let accessStatus = BetaFeaturesWindowController.wrapping("")
    let accessButton = NSButton(title: "Open Accessibility Settings…", target: nil, action: nil)

    init(settings: Settings = .shared, accessibilityAllowed: @escaping () -> Bool = { AccessibilityAccess.isTrusted }) {
        self.settings = settings
        self.accessibility = accessibilityAllowed
    }

    func makeView() -> NSView {
        enableCheckbox.target = self
        enableCheckbox.action = #selector(toggled)
        keepAboveCheckbox.target = self
        keepAboveCheckbox.action = #selector(keepAboveToggled)
        stylePopup.addItems(withTitles: ["Bar", "Dock"])
        stylePopup.target = self
        stylePopup.action = #selector(styleChanged)
        alignmentPopup.addItems(withTitles: ["Left", "Center"])
        alignmentPopup.target = self
        alignmentPopup.action = #selector(alignmentChanged)
        // One change when the slider is let go, not one per step.
        sizeSlider.isContinuous = false
        sizeSlider.target = self
        sizeSlider.action = #selector(sizeChanged)
        sizeSlider.widthAnchor.constraint(equalToConstant: 160).isActive = true
        accessButton.target = self
        accessButton.action = #selector(openAccessibility)
        accessButton.bezelStyle = .rounded
        accessButton.controlSize = .small
        hiddenCaption.textColor = .secondaryLabelColor
        hiddenStack.orientation = .vertical
        hiddenStack.alignment = .leading
        hiddenStack.spacing = 4
        let styleRow = NSStackView(views: [styleCaption, stylePopup])
        styleRow.spacing = 8
        let alignmentRow = NSStackView(views: [alignmentCaption, alignmentPopup])
        alignmentRow.spacing = 8
        let sizeRow = NSStackView(views: [sizeCaption, sizeSlider, sizeValue])
        sizeRow.spacing = 8
        let column = NSStackView(views: [enableCheckbox, styleRow, alignmentRow, sizeRow, keepAboveCheckbox, hiddenCaption, hiddenStack, note, accessStatus, accessButton])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        tokens = [settings.observe(Settings.Key.taskbarEnabled) { [weak self] in self?.refresh() },
                  settings.observe(Settings.Key.taskbarStyle) { [weak self] in self?.refresh() },
                  settings.observe(Settings.Key.taskbarAppsAlignment) { [weak self] in self?.refresh() },
                  settings.observe(Settings.Key.taskbarSize) { [weak self] in self?.refresh() },
                  settings.observe(Settings.Key.taskbarKeepWindowsAbove) { [weak self] in self?.refresh() },
                  settings.observe(Settings.Key.taskbarHiddenApps) { [weak self] in self?.refresh() }]
        refresh()
        return column
    }

    @objc private func toggled() {
        let on = enableCheckbox.state == .on
        if on && !accessibility() { AccessibilityAccess.request() }
        settings.taskbarEnabled = on
    }

    @objc private func styleChanged() {
        settings.taskbarStyle = stylePopup.indexOfSelectedItem == 1 ? .dock : .bar
    }

    @objc private func alignmentChanged() {
        settings.taskbarAppsAlignment = alignmentPopup.indexOfSelectedItem == 1 ? .center : .left
    }

    @objc private func sizeChanged() {
        settings.taskbarSize = Int(sizeSlider.doubleValue.rounded())
    }

    @objc private func keepAboveToggled() {
        settings.taskbarKeepWindowsAbove = keepAboveCheckbox.state == .on
    }

    @objc private func openAccessibility() { AccessibilityAccess.openSettings() }

    @objc private func removeHidden(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        settings.taskbarHiddenApps = settings.taskbarHiddenApps.filter { $0 != id }
    }

    func refresh() {
        let on = settings.taskbarEnabled
        enableCheckbox.state = on ? .on : .off
        stylePopup.selectItem(at: settings.taskbarStyle == .dock ? 1 : 0)
        stylePopup.isEnabled = on
        // The Dock look takes its size, position and behaviour from the person's own Dock settings: only the bar has these.
        let isBar = settings.taskbarStyle == .bar
        alignmentPopup.selectItem(at: settings.taskbarAppsAlignment == .center ? 1 : 0)
        alignmentPopup.isEnabled = on && isBar
        sizeSlider.integerValue = settings.taskbarSize
        sizeSlider.isEnabled = on && isBar
        sizeValue.stringValue = "\(settings.taskbarSize)"
        keepAboveCheckbox.state = settings.taskbarKeepWindowsAbove ? .on : .off
        keepAboveCheckbox.isEnabled = on && isBar
        let hidden = settings.taskbarHiddenApps
        hiddenCaption.isHidden = hidden.isEmpty
        hiddenStack.isHidden = hidden.isEmpty
        hiddenStack.arrangedSubviews.forEach { hiddenStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        for id in hidden {
            let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                .map { FileManager.default.displayName(atPath: $0.path) } ?? id
            let label = NSTextField(labelWithString: name)
            let remove = NSButton(title: "Remove", target: self, action: #selector(removeHidden(_:)))
            remove.identifier = NSUserInterfaceItemIdentifier(id)
            remove.bezelStyle = .rounded
            remove.controlSize = .small
            let row = NSStackView(views: [label, remove])
            row.spacing = 8
            hiddenStack.addArrangedSubview(row)
        }
        let allowed = accessibility()
        accessStatus.isHidden = !on
        accessButton.isHidden = !on || allowed
        accessStatus.stringValue = allowed
            ? "Accessibility: allowed. Anode reads the Dock's icons and passes your clicks and menus to it."
            : "Accessibility: not allowed yet. Allow Anode in Accessibility and the bar appears within a couple of seconds."
        accessStatus.textColor = allowed ? .secondaryLabelColor : .systemOrange
        layoutChanged?()
    }
}
