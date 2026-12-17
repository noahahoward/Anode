import Foundation

/// What the divider's menu offers, as the real Dock's does (read from the real Dock: Turn Hiding On/Off, Turn Magnification On/Off,
/// Position on Screen, Minimize Using, a line, Dock Settings…), worded from the person's own settings. Pure.
public enum DockDividerMenu {
    public enum Action: Equatable {
        case setHiding(Bool)
        case setMagnification(Bool)
        case setPosition(DockOrientation)
        case setMinimizeEffect(String)
        case openSettings
    }

    public indirect enum Entry: Equatable {
        case item(title: String, checked: Bool, action: Action)
        case submenu(title: String, entries: [Entry])
        case separator
    }

    public static func entries(for p: DockPreferences) -> [Entry] {
        [
            .item(title: p.autohide ? "Turn Hiding Off" : "Turn Hiding On", checked: false, action: .setHiding(!p.autohide)),
            .item(title: p.magnification ? "Turn Magnification Off" : "Turn Magnification On", checked: false,
                  action: .setMagnification(!p.magnification)),
            .submenu(title: "Position on Screen", entries: [
                .item(title: "Left", checked: p.orientation == .left, action: .setPosition(.left)),
                .item(title: "Bottom", checked: p.orientation == .bottom, action: .setPosition(.bottom)),
                .item(title: "Right", checked: p.orientation == .right, action: .setPosition(.right)),
            ]),
            .submenu(title: "Minimize Using", entries: [
                .item(title: "Genie Effect", checked: p.minimizeEffect == "genie", action: .setMinimizeEffect("genie")),
                .item(title: "Scale Effect", checked: p.minimizeEffect == "scale", action: .setMinimizeEffect("scale")),
            ]),
            .separator,
            .item(title: "Dock Settings…", checked: false, action: .openSettings),
        ]
    }
}
