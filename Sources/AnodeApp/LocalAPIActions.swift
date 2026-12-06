import Foundation
import PowerKit

// The changes the local API may make, and the state it reports about them. Two protocols, one for Charge Control and one for
// Keep Awake, so the backend and its tests never need the real controllers; each controller conforms (in its own file, where
// it can reach what is private to it).
//
// The rules every call here follows:
//   · main thread, like everything those controllers do;
//   · asking for the state something is already in changes nothing;
//   · a refusal changes nothing, and says why in a plain sentence and a short code;
//   · nothing here runs sudo, puts up a window or asks for a password: what needs the helper is refused when the helper is
//     not there, and Always Stay Awake is not reachable from here at all.

enum LocalAPIOutcome: Equatable {
    case done
    case refused(code: String, message: String)
}

struct ChargeAPIState: Equatable {
    /// Charge Control is switched on and holding macOS's settings.
    var running: Bool
    var statusText: String
    /// The limit the person (or their week) has set: what the Battery menu shows and changes.
    var limitAsSet: Int
    /// The limit macOS is being given now, which differs while Ready By holds lower, heat pauses, and so on; nil while off.
    var limitInForce: Int?
    /// In a few words, why `limitInForce` is what it is (`ChargeController.logWords`); nil while off.
    var reason: String?
    var fullChargeRequested: Bool
    var softDrainRequested: Bool
    var hardDrainRunning: Bool
    var readyByEnabled: Bool
    var readyByMinutesAfterMidnight: Int
    var weekScheduleOn: Bool
    var helperAvailable: Bool
    var batteryPercent: Int?
    var cablePresent: Bool
}

protocol ChargeAPIControlling: AnyObject {
    var apiState: ChargeAPIState { get }
    func apiSetLimit(_ percent: Int) -> LocalAPIOutcome
    func apiSetFullCharge(_ on: Bool) -> LocalAPIOutcome
    func apiSetSoftDrain(_ on: Bool) -> LocalAPIOutcome
    func apiSetReadyBy(on: Bool, minutesAfterMidnight: Int?) -> LocalAPIOutcome
}

struct KeepAwakeAPIState: Equatable {
    /// The Keep Awake box in Beta Features is ticked.
    var enabledInSettings: Bool
    /// `"never-sleep"`, `"always-awake"` (reported, never started from here), or nil when off.
    var mode: String?
    var endsAt: Date?
    /// The session was started through the API.
    var startedByProgram: Bool
}

protocol KeepAwakeAPIControlling: AnyObject {
    var apiState: KeepAwakeAPIState { get }
    func apiStartNeverSleep(minutes: Int?) -> LocalAPIOutcome
    func apiStop() -> LocalAPIOutcome
}

enum LocalAPIRefusal {
    static func chargeOff() -> LocalAPIOutcome {
        .refused(code: "charge_off", message: "Charge Control is off. Turn it on in Anode's Beta Features first.")
    }
}
