import Foundation

/// Where the apps sit along the taskbar: against the search button on the left, or centred. The minimized windows, the
/// eye and the Trash are always on the other side.
public enum TaskbarAlignment: String, CaseIterable {
    case left, center
}
