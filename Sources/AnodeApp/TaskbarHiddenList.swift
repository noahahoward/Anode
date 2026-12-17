import AppKit
import PowerKit

/// The pop-up list above the eye button: the apps hidden from the bar, by icon and name. A click brings the app forward;
/// "Show in the bar" takes it off the hidden list. Closing it (a click anywhere else, or the app losing focus) calls
/// `onClose`, which locks the section again.
final class TaskbarHiddenList {
    var onClose: () -> Void = {}
    private var panel: NSPanel?
    private var monitor: Any?
    private let rowHeight: CGFloat = 30
    private let width: CGFloat = 260

    var isOpen: Bool { panel?.isVisible == true }

    /// `anchor` is the eye button in the window server's coordinates. `apps` empty shows a short note instead.
    func show(apps: [TaskbarItem], message: String? = nil, anchor: CGRect, onOpen: @escaping (TaskbarItem) -> Void, onShow: @escaping (TaskbarItem) -> Void) {
        close(notify: false)
        let apps = message == nil ? apps : []
        let rows = max(1, apps.count)
        let height = CGFloat(rows) * rowHeight + 12
        let content = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        content.material = .menu
        content.blendingMode = .behindWindow
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 8

        if apps.isEmpty || message != nil {
            let label = NSTextField(labelWithString: message ?? "No apps are hidden")
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.sizeToFit()
            // Centred both ways: a text field draws from the top of its frame, so the frame is as tall as the text.
            label.frame = NSRect(x: (width - label.frame.width) / 2, y: (height - label.frame.height) / 2,
                                 width: label.frame.width, height: label.frame.height)
            content.addSubview(label)
        }
        for (i, app) in apps.enumerated() {
            let y = height - 6 - CGFloat(i + 1) * rowHeight
            let row = HiddenRow(frame: NSRect(x: 6, y: y, width: width - 12, height: rowHeight), item: app,
                                onOpen: { [weak self] in self?.close(); onOpen(app) },
                                onShow: { [weak self] in self?.close(); onShow(app) })
            content.addSubview(row)
        }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let top = primaryHeight - anchor.minY
        var x = anchor.maxX - width
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: anchor.midX, y: top - 1)) }) ?? NSScreen.main {
            x = min(max(x, screen.frame.minX + 4), screen.frame.maxX - width - 4)
        }
        let panel = NSPanel(contentRect: NSRect(x: x, y: top + 4, width: width, height: height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.contentView = content
        panel.orderFrontRegardless()
        self.panel = panel
        // A click anywhere that is not this list closes it. The eye button's own click is handled by the bar (it toggles).
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, let panel = self.panel, !panel.frame.contains(NSEvent.mouseLocation) else { return }
            self.close()
        }
    }

    func close() { close(notify: true) }

    private func close(notify: Bool) {
        let wasOpen = panel != nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        if notify, wasOpen { onClose() }
    }
}

private final class HiddenRow: NSView {
    private let onOpen: () -> Void
    private let onShow: () -> Void
    private var hovering = false
    private let button: NSButton

    init(frame: NSRect, item: TaskbarItem, onOpen: @escaping () -> Void, onShow: @escaping () -> Void) {
        self.onOpen = onOpen
        self.onShow = onShow
        button = NSButton(title: "Show in the bar", target: nil, action: nil)
        super.init(frame: frame)
        let icon = NSImageView(frame: NSRect(x: 6, y: 5, width: 20, height: 20))
        if let path = item.url?.path { icon.image = NSWorkspace.shared.icon(forFile: path) }
        addSubview(icon)
        let name = NSTextField(labelWithString: item.title)
        name.lineBreakMode = .byTruncatingTail
        name.sizeToFit()
        let nameHeight = name.frame.height
        name.frame = NSRect(x: 32, y: (frame.height - nameHeight) / 2, width: 100, height: nameHeight)
        addSubview(name)
        button.bezelStyle = .inline
        button.controlSize = .small
        button.font = .systemFont(ofSize: 10)
        button.frame = NSRect(x: frame.width - 100, y: 5, width: 94, height: 20)
        button.target = self
        button.action = #selector(showPressed)
        addSubview(button)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func showPressed() { onShow() }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func mouseUp(with event: NSEvent) { onOpen() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard hovering else { return }
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
    }
}
