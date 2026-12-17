import Foundation

/// The decisions the taskbar's Dock watcher makes that need no Dock to test.
public enum TaskbarDockWatch {
    /// Must the watcher attach to the Dock's list again? Yes when the Dock process is not the one it is attached to (the
    /// Dock restarts whenever its settings change), or when the list it holds no longer answers. Nothing attached yet is
    /// not a reason: the first attach is the watcher's start, not a repair.
    public static func shouldReattach(attachedPID: pid_t?, currentPID: pid_t?, listAnswers: Bool) -> Bool {
        guard let attachedPID else { return false }
        if currentPID != attachedPID { return true }
        return !listAnswers
    }
}
