import Foundation

/// When the bar looks at the Dock again after something that may have changed what it shows (a different app in front, an app
/// launched or quit). The Dock updates its own dots and badges a moment after the app does and tells nobody, so the bar looks
/// often at first and then less often, and stops after `burstDelays.last` seconds: no polling while nothing happens.
public enum TaskbarRefreshPlan {
    /// Seconds after the trigger.
    public static let burstDelays: [TimeInterval] = [0.3, 0.7, 1.2, 2, 3, 4.5]
}
