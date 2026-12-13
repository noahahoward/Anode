import AppKit
import PowerKit

/// The control strip at the top of the Fans tab: one row per fan, each
/// `[ name ] [ ——slider—— ] [ reading ] [ ❄︎ ] [ ✕ ]`.
///
/// The slider is a LIVE GAUGE until this app has asked for something. It is drawn
/// faded so it reads as "not yours yet", but it is not `isEnabled = false`: a
/// disabled slider cannot be grabbed, and grabbing it is precisely how a user
/// says they want control. Grabbing a faded knob, or pressing ❄︎, is what starts
/// the privileged half — visibly, and never behind the user's back.
///
/// The trust model behind all of this is written out at the top of
/// `FanLink.swift`, and the decision machinery — what a grab means in each state,
/// what a cancel leaves behind — is `FanSession` in `FanControl.swift`, which
/// this view is a rendering of. The two things this file adds are the pixels and
/// the one honest way it has found to elevate.
///
/// ─────────────────────────────────────────────────────────────────────────────
/// HOW THE HELPER GETS STARTED, AND WHY IT IS THIS WAY.
///
/// The app cannot become root, and it must not pretend to. For STARTING A
/// SESSION HELPER — the subject of this section; the install button below is a
/// different decision and reaches a different answer — two routes were available
/// and only one of them survives contact with this project's own trust model:
///
///   * `osascript`'s `do shell script … with administrator privileges` puts up
///     the system authentication dialog. It is one click and a password — and it
///     shows the user NOTHING about what they are authorising. That is fatal
///     here. The whole security argument for this feature (FanLink.swift, and
///     the helper's own startup banner) is that no signature verifies the helper
///     before it runs as root, so THE USER DOES, by reading the path they type
///     after `sudo`. A password box that names no path replaces a check by a
///     person with a reflex. `FanLink.swift` already rejected a design for
///     exactly this reason: it "trains a user to type their password whenever an
///     app asks — which is a worse hole than the one the pin closed". Worse
///     still, a helper started that way is detached, so ⌃C — the documented and
///     only way to stop it — no longer applies, leaving a root process the user
///     has no obvious way to end.
///
///   * TERMINAL, PRE-FILLED. This is what is implemented. The app writes a short
///     script, opens it in Terminal, and the script prints the exact command,
///     says what it is about to do, and only then runs it. The user reads the
///     path, then authenticates at `sudo`'s own prompt in a window they can see.
///     Everything the existing design depends on stays true: `sudo` sets
///     `SUDO_UID`, so the helper serves the right user; the helper's startup
///     disclosure (client path, cdhash, uid, socket) is printed where a person
///     is actually looking; and ⌃C still stops it.
///
/// It is opened through LaunchServices (`open -a Terminal`) rather than Apple
/// events, so it needs no Automation permission and cannot be silently denied by
/// TCC. If it fails anyway, the command goes to the clipboard and the strip says
/// so — the app degrades to instructions, never to a half-state.
///
/// Nothing here elevates when a helper is already running. In that case a grab is
/// just a socket write, with no prompt of any kind.
///
/// ─────────────────────────────────────────────────────────────────────────────
/// AND THE OTHER BUTTON: INSTALL ANODE HELPER.
///
/// Everything above is the SESSION path and it has not changed. What was added is
/// an explicit, one-time install — the button, not the slider — that puts the
/// helper somewhere only root can write and hands launchd a plist naming it.
/// After that, fan control works with no prompt of any kind, across rebuilds and
/// across reboots. `FanDaemon.swift` has the route, the evidence for it, and what
/// it costs; `FanElevation` has the one authorisation.
///
/// The objection above — that a password box naming no path replaces a check by a
/// person with a reflex — is answered rather than ignored. The sheet below names
/// both files, the exact command and what is being given up, and the system
/// dialog raised afterwards carries `FanElevation.installPrompt`, which names the
/// two paths again. It is also a thing the user went looking for, once, rather
/// than something that happens because they touched a slider.
///
/// A DEVELOPER SHOULD PROBABLY NOT PRESS IT. A rebuild does not break the install
/// — that is the whole point — but the session helper is the stronger of the two
/// and costs one command. The strip says so.
/// ─────────────────────────────────────────────────────────────────────────────
final class FanControlPanel: NSView {

    /// Told when the strip's height changes, so the pane can resize it. A view
    /// that grows a row per fan cannot have its height fixed at construction.
    var onLayoutChanged: (() -> Void)?

    /// How long to wait for a helper the user is starting by hand. Generous
    /// because the wait includes finding the Terminal window, reading the path
    /// and typing a password — and because the cost of giving up too early is a
    /// helper that arrives to find nobody queued anything for it.
    private static let startTimeout: TimeInterval = 180

    /// Shared with Charge Control: the helper takes one client, and a client leaving releases the fans and ends a
    /// discharge. See `HelperConnection`.
    private let link: HelperConnection
    private let settings: Settings
    /// Internal so the tests can put the strip in a state (connected, a fan held) that otherwise takes the helper.
    var session: FanSession
    private var fans: [FanInfo] = []
    /// The helper's last word, shown verbatim. Its refusals name the reason, and
    /// paraphrasing them here would be a second place to keep in step.
    ///
    /// It fades after a while so it cannot sit on top of the standing hint — the
    /// start command — for the rest of the session. Set it through `say`.
    private var note: String?
    private var noteAt = Date.distantPast
    private static let noteLifetime: TimeInterval = 10

    private func say(_ text: String?) {
        note = text
        noteAt = Date()
    }

    /// The shared connection's `resets` when this strip last knew where it stood. A reset this strip did not cause
    /// (the helper dropped the socket and Charge Control opened a new one, say) means the helper handed back every
    /// fan with the old socket; see `noticeResets`.
    private var seenResets = 0

    private var lastConnectAttempt = Date.distantPast
    private var lastPing = Date.distantPast
    private var connecting = false
    private var startDeadline: Date?
    private var pollTimer: Timer?

    /// Is the daemon installed, and what did it last say it speaks?
    ///
    /// `installed` is a file check and costs nothing, but it is a syscall on
    /// every render, so it is cached and refreshed on the ticks that could have
    /// changed it. `daemonVersion` comes from the helper's answer to `hello`.
    private var installed = FanDaemon.isInstalled()
    /// Whether the helper is installed, read on every tick. A var only so a test can answer without looking at the
    /// machine it runs on.
    var helperInstalledCheck: () -> Bool = { FanDaemon.isInstalled() }
    private var daemonVersion: Int?
    /// True while a system authorisation dialog is up, so a second press cannot
    /// stack two of them.
    private var elevating = false
    private let installSteps: InstallSteps
    /// Told when an uninstall of the helper finished: Charge Control, in the app.
    private let helperUninstalled: () -> Void

    private var daemonState: FanDaemon.State {
        FanDaemon.state(installed: installed,
                        answered: { if case .connected = session.helper { return true }
                                    return false }(),
                        helloVersion: daemonVersion)
    }

    private let stack = NSStackView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let hintField = NSTextField(labelWithString: "")
    private let fanRows = NSStackView()

    /// How many fan rows are on screen. For tests: "is there a control surface
    /// here" is the whole question this panel got wrong, and it is answerable
    /// only by counting what was actually built — asserting that the source
    /// contains the line meant to hide them proved exactly nothing the last time.
    var controlRowCount: Int { fanRows.arrangedSubviews.count }

    /// Is this app holding a fan right now?
    ///
    /// Read by the sampler, which re-reads fan speed every tick while it is true
    /// — a held fan's rpm is the feedback for a control the user has hold of, not
    /// a reading that can wait five seconds.
    var isDriving: Bool { session.isDriving }
    private let buttonRow = NSStackView()
    /// Shown only on a machine where one knob could drive every fan.
    private let syncToggle = NSButton()
    /// The hold: its owner, and the block under the sliders that switches it on and sets it.
    private let curveHost: FanCurveHost
    private let curveBlock = NSStackView()
    private let curveToggle = NSButton()
    private let curveStatus = NSTextField(wrappingLabelWithString: "")
    private let curveSensorPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// The hold's controls: the target, the temperature the fans are at full speed by, and how hard to fight for it.
    private let holdTargetSlider = NSSlider(value: 70, minValue: FanHold.targetRange.lowerBound,
                                            maxValue: FanHold.targetRange.upperBound, target: nil, action: nil)
    private let holdTargetValue = NSTextField(labelWithString: "")
    private let holdMaxSlider = NSSlider(value: 90, minValue: FanHold.lowestMaxC, maxValue: 90, target: nil, action: nil)
    private let holdMaxValue = NSTextField(labelWithString: "")
    private let holdMaxRow = NSStackView()
    private let holdAggressivenessControl = NSSegmentedControl(labels: FanHoldAggressiveness.allCases.map(\.title),
                                                               trackingMode: .selectOne, target: nil, action: nil)
    private let holdTargetRow = NSStackView()
    private let holdAggressivenessRow = NSStackView()
    private let holdNote = NSTextField(wrappingLabelWithString: "")
    /// Right under the curve's status line, and shown only when the helper is too old to drive the curve: the status
    /// line says to update it, and the button that does it has to be where that sentence is.
    private let curveUpdateButton = NSButton()
    /// Is the helper on disk a different build from the one inside this app? Read once (it may hash two 6 MB files) and
    /// again after an install, not on every redraw.
    private var helperBuildIsStale: Bool {
        if let cached = helperBuildIsStaleCache { return cached }
        let matches = helperBuildMatches?() ?? FanDaemon.installedBuildMatchesBundle(bundled: bundledHelperURL())
        let stale = installed && matches == false
        helperBuildIsStaleCache = stale
        return stale
    }
    private var helperBuildIsStaleCache: Bool?
    /// For tests: stands in for comparing the helper on disk with the one in the app (true: the same build).
    var helperBuildMatches: (() -> Bool?)? { didSet { helperBuildIsStaleCache = nil } }
    private var sliders: [Int: GaugeSlider] = [:]
    private var valueLabels: [Int: NSTextField] = [:]
    private var boostButtons: [Int: NSButton] = [:]
    private var releaseButtons: [Int: NSButton] = [:]

    /// `settings`, `link`, `installSteps` and `helperUninstalled` are the app's own except in tests.
    init(frame: NSRect, settings: Settings, link: HelperConnection, installSteps: InstallSteps = .real,
         helperUninstalled: @escaping () -> Void = { ChargeController.current?.helperUninstalled() },
         curve: FanCurveHost? = nil) {
        self.settings = settings
        self.curveHost = curve ?? (settings === Settings.shared ? FanCurveHost.shared : FanCurveHost(settings: settings))
        self.link = link
        self.installSteps = installSteps
        self.helperUninstalled = helperUninstalled
        session = FanSession(enabled: settings.fanControlEnabled)
        seenResets = link.resets
        super.init(frame: frame)
        build()
        render()
    }

    override convenience init(frame: NSRect) {
        self.init(frame: frame, settings: .shared, link: .shared)
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit { pollTimer?.invalidate() }

    override var isFlipped: Bool { true }

    /// Height this strip wants right now. Read by the pane after every render.
    var preferredHeight: CGFloat {
        max(46, ceil(stack.fittingSize.height))
    }

    // ── Lifecycle ───────────────────────────────────────────────────────────

    /// New fan readings, once per tick while the tab is on screen.
    func update(fans: [FanInfo]) {
        self.fans = fans
        session.enabled = settings.fanControlEnabled
        if note != nil, Date().timeIntervalSince(noteAt) > Self.noteLifetime { note = nil }
        // Re-read rather than cached forever: an uninstall can also be run from a
        // terminal, and a strip still offering "Uninstall" for a daemon that is
        // gone would be the one place a user could not see it. Skipped while a
        // dialog is up, where the answer is about to arrive anyway.
        if !elevating { installed = helperInstalledCheck() }
        noticeResets()
        upkeep()
        render()
    }

    /// The app is going away.
    ///
    /// Closing the socket IS the release: the helper hands the fans back when its
    /// client disappears, so quitting takes the same path a crash takes and the
    /// path that matters is the one exercised every day. The socket is shared with
    /// Charge Control, so this lets go of the strip's hold on it; it closes when
    /// the last holder lets go, which on a quit is straight after.
    func teardown() {
        endPolling()
        link.release(.fans)
        seenResets = link.resets
    }

    // ── Connection ──────────────────────────────────────────────────────────

    /// Keep what the strip believes in step with what is actually on the socket.
    private func upkeep() {
        guard session.enabled else { return }
        switch session.helper {
        case .connected:
            // A helper that dies while nothing is being dragged is otherwise
            // invisible — our end of the socket stays open until something tries
            // to use it, and until then the strip would go on claiming manual
            // control of fans that were handed back seconds ago. `ping` is a
            // `hello`, which writes nothing.
            guard Date().timeIntervalSince(lastPing) > 5 else { return }
            lastPing = Date()
            link.ping { [weak self] in self?.linkAnswered($0) }
        case .starting:
            return   // the poll timer owns this state
        case .absent, .refused:
            // Retried on a timer rather than only on a button, so a helper
            // started in a terminal by hand is noticed within a few seconds. The
            // attempt is a socket() and a connect() that fails immediately when
            // nothing is listening — cheaper than the tick that triggers it.
            guard Date().timeIntervalSince(lastConnectAttempt) > 5 else { return }
            attemptConnect()
        }
    }

    private func attemptConnect() {
        guard !connecting else { return }
        connecting = true
        lastConnectAttempt = Date()
        link.connect(for: .fans) { [weak self] status in
            guard let self else { return }
            self.connecting = false
            self.linkAnswered(status)
        }
    }

    /// The socket this strip was connected on was closed or replaced by someone else: the helper took that as its
    /// client leaving and handed every fan back. Treated exactly as the helper going away; the ordinary reconnect
    /// then finds it again with nothing held. Resets this strip caused itself (its own release, its own connect)
    /// are taken in without that.
    ///
    /// With Charge Control never switched on, the only resets are this strip's own and a socket that died under a
    /// failed command, which the next ping would have reported as the helper gone anyway.
    private func noticeResets() {
        guard link.resets != seenResets else { return }
        seenResets = link.resets
        guard case .connected = session.helper else { return }
        linkAnswered(.notRunning)
    }

    private func linkAnswered(_ status: FanControlLink.Status) {
        // News about the socket from before this answer comes first.
        noticeResets()
        // While a helper is being started by hand, "nothing is listening" is not
        // news — it is what waiting looks like. Only a connection or a refusal
        // ends the wait, so a slow password prompt does not throw away the
        // request the user queued.
        if case .starting = session.mode, case .notRunning = status { return }

        if case .connected(_, let version) = status { daemonVersion = version }
        if case .connected = status {
            endPolling()
            lastPing = Date()
        }
        let before = session.helper
        let queued = session.helperBecame(Self.helper(from: status))
        // A message about the previous state is worse than no message at all.
        if session.helper != before { say(nil) }
        for command in queued { send(command) }
        render()
    }

    private static func helper(from status: FanControlLink.Status) -> FanSession.Helper {
        switch status {
        case .connected(let n, _):        return .connected(fanCount: n)
        case .refused(let why):           return .refused(why)
        case .notRunning, .disconnected:  return .absent
        }
    }

    private func send(_ command: FanCommand) {
        link.send(command) { [weak self] reply in
            guard let self else { return }
            self.session.completed(command, ok: reply.ok)
            self.say(reply.message)
            self.render()
        }
        // This strip's own "release everything" counts as a reset for Charge Control, not for this strip.
        if case .releaseAll = command { seenResets = link.resets }
    }

    // ── Gestures ────────────────────────────────────────────────────────────

    @objc private func sliderChanged(_ sender: NSSlider) {
        guard let limits = limits(for: sender.tag) else { return }
        gesture(.setSpeed(index: sender.tag, rpm: sender.doubleValue, limits: limits))
    }

    @objc private func boostTapped(_ sender: NSButton) {
        guard let limits = limits(for: sender.tag) else { return }
        gesture(.fullSpeed(index: sender.tag, limits: limits))
    }

    /// ✕ — hand the fans back AND switch fan control off.
    ///
    /// It used to release and leave the feature on, which put the strip in the
    /// state a user called out by name: fans on automatic, "macOS is deciding"
    /// written across the top, and fan control still switched on underneath. That
    /// is a distinction the strip could explain but nobody asked for. There are
    /// two states worth having — this app is driving, or macOS is — and ✕ is how
    /// you get to the second one.
    ///
    /// `disableTapped` is the same button under a label; ✕ is its shortcut, sat
    /// next to the fan it undoes.
    @objc private func releaseTapped() {
        disableTapped()
    }

    private func gesture(_ g: FanSession.Gesture) {
        // NOTHING implicitly installs a root daemon. The controls that could
        // reach here are already inert without the helper — this is the
        // invariant behind that, in one place, so a control added later cannot
        // quietly reopen the road. Installing is the button's job, and only the
        // button's: it is the one place a user has said the word.
        guard installed else { return render() }
        // Grabbing a knob is the first thing most people will try, and it must
        // not silently do nothing just because the feature ships off. The sheet
        // is the same one the "Turn On" button shows, because it is the same
        // decision.
        if !settings.fanControlEnabled {
            if case .release = g { return render() }
            // THE ASKED-FOR SPEED IS HELD ACROSS THE SHEET.
            //
            // The sheet is modal and the strip keeps ticking behind it, and a tick
            // re-renders every knob from `session.asked` — which is still nil,
            // because the gesture that would set it is what is waiting on this
            // answer. So the knob sprang back to the live reading while the
            // question was still on screen, and answering yes left the fans where
            // they had been rather than where they had been dragged to. Reported
            // exactly: it moves, it asks, it goes back, and you have to do it
            // again.
            //
            // Held here rather than in the session, because the session must not
            // record a request the user has not agreed to yet.
            wanted(from: g).map { pendingWish[$0.index] = $0.rpm }
            let agreed = ensureFanControlIsOn()
            // Cleared BEFORE the cancel re-renders, not after. On `defer` it
            // survived into that render and left the knob sitting at a speed the
            // user had just declined to authorise — the opposite of the bug this
            // fixes, and the same shape.
            pendingWish.removeAll()
            guard agreed else { return render() }
        }
        // Handing the fans back ends the curve, and with it fan control when the curve was what turned it on. A speed
        // the person sets by hand is fan control being used, so it stays on (the host clears the memory).
        let curveStartedFanControl = settings.fanCurveStartedFanControl && curveHost.controller != nil
        curveStepsAside()
        perform(session.apply(g))
        if curveStartedFanControl, case .release = g { turnFanControlOff() }
    }

    /// The Hardware View's fan slider, as the same gesture this strip's own slider sends: a speed (`rpm`) is `setSpeed` with that
    /// fan's limits, and nil (the fan's chip pressed) is `release`, which hands every fan back as the strip's does. It goes
    /// through `gesture`, so nothing installs the helper for it (without the daemon it only re-renders), and the first speed
    /// asks the same consent question when fan control is still off. `current` is the newest sensor reading: this strip is
    /// told the fans only while the Fans tab is on screen, so it cannot be relied on for the limits.
    func hardwareViewFan(index: Int, rpm: Double?, fans current: [FanInfo]) {
        // This strip's own copies of these answers are refreshed on its tab's ticks only.
        session.enabled = settings.fanControlEnabled
        installed = helperInstalledCheck()
        guard let rpm else { return gesture(.release) }
        guard let fan = current.first(where: { $0.index == index }) else { return }
        gesture(.setSpeed(index: index, rpm: rpm, limits: FanPolicy.Limits(minRPM: fan.minRPM, maxRPM: fan.maxRPM)))
    }

    /// The speed a gesture is asking for, if it is asking for one.
    private func wanted(from g: FanSession.Gesture) -> (index: Int, rpm: Double)? {
        switch g {
        case .setSpeed(let i, let rpm, _):  return (i, rpm)
        case .fullSpeed(let i, let limits): return (i, limits.maxRPM)
        case .release:                      return nil
        }
    }

    /// What the user has dragged to but not yet agreed to. Read by `applyReading`
    /// so a tick behind the consent sheet cannot undo the drag that raised it.
    private var pendingWish: [Int: Double] = [:]

    /// Switch fan control on if it is not already, having asked. Returns false if
    /// the user said no.
    ///
    /// Factored out because a synced drag is many gestures and this must happen
    /// exactly once for the lot: per-gesture, a two-fan machine would put up two
    /// sheets, and cancelling the first would be answered by the second.
    private func ensureFanControlIsOn() -> Bool {
        guard !settings.fanControlEnabled else { return true }
        // Read once is read. The disclosure explains what the helper is; the thing
        // that actually gates it is the Terminal window and the password, and this
        // does not touch either. Someone adjusting fans daily should not be made
        // to re-read it daily.
        if !settings.fanDisclosureSeen {
            guard confirmTurnOn() else { return false }
        }
        settings.fanControlEnabled = true
        session.enabled = true
        curveHost.retry()
        return true
    }

    private func perform(_ effect: FanSession.Effect) {
        switch effect {
        case .nothing(let why):
            say(why)
        case .send(let command):
            say(nil)
            send(command)
        case .startHelper:
            startHelper()
        case .abandonStart:
            endPolling()
            say("Cancelled. Nothing was written — the fans are on automatic.")
        }
        render()
    }

    /// Start the privileged half, in front of the user. See the note at the top
    /// of this file for why it is a Terminal window and not a password box.
    private func startHelper() {
        // With the daemon installed there is nothing to start by hand: launchd
        // holds the socket and starts the helper when we connect to it. So
        // connect, right now, rather than opening a Terminal window that would
        // make a mess of a working install — and rather than waiting for the
        // five-second reconnect tick, which is a long time to hold a slider and
        // watch a fan not move.
        if installed {
            // STAY IN `.starting`. This used to drop to `.absent` first, to get
            // out of a state the reconnect poll owns — and `helperBecame` clears
            // the pending request for anything that is not `.starting`, which is
            // correct for it and fatal here. The knob showed the asked-for speed,
            // the connect round-tripped in about a tenth of a second, and by the
            // time the helper answered there was nothing left to send. Reported
            // as: it goes there, stays a moment, then snaps back.
            //
            // Nothing needs the intermediate state. `attemptConnect` is called
            // directly rather than through the poll, a successful connect flushes
            // what is pending, and the deadline below is what gives up if the
            // socket is dead despite the daemon being installed.
            say(FanDaemon.summary(daemonState))
            lastConnectAttempt = .distantPast
            startDeadline = Date().addingTimeInterval(Self.startTimeout)
            beginPolling()
            return attemptConnect()
        }
        let command = Self.startCommand()
        switch FanHelperLaunch.start(command: command) {
        case .openedTerminal:
            say(nil)
            startDeadline = Date().addingTimeInterval(Self.startTimeout)
            beginPolling()
        case .failed(let why):
            // No half-state: back to automatic, with the command to hand. The
            // ordinary reconnect poll will find the helper if they run it.
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            session.helperBecame(.absent)
            endPolling()
            say("Could not open Terminal (\(why)). The command is on your clipboard — "
              + "run it in a terminal and this will connect on its own.")
        }
    }

    private func beginPolling() {
        pollTimer?.invalidate()
        // A timer as well as the sample tick, so the helper coming up is noticed
        // even if the user has switched to another tab while typing a password.
        // Only while the helper is starting; the helper coming up is noticed within 1.2 s instead of 1 s.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.pollWhileStarting()
        }.coalescing(tolerance: 0.2)
    }

    private func endPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        startDeadline = nil
    }

    private func pollWhileStarting() {
        guard case .starting = session.mode else { return endPolling() }
        if let deadline = startDeadline, Date() > deadline {
            endPolling()
            session.helperBecame(.absent)
            say("The Anode helper did not start. Nothing was written — "
              + "the fans are on automatic.")
            return render()
        }
        attemptConnect()
    }

    // ── The on/off decision ─────────────────────────────────────────────────

    /// The disclosure, shown before the feature is switched on for the first
    /// time — which now only ever happens by grabbing a slider or pressing ❄︎.
    private func confirmTurnOn() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Turn on fan control?"
        // In PowerKit so a test holds it to the helper's whole vocabulary: the
        // helper this starts also sets the charge limit and cuts the charger.
        alert.informativeText = FanElevation.sessionDisclosure
        let command = NSTextField(labelWithString: Self.startCommand())
        command.font = Palette.Font.mono(11)
        command.isSelectable = true
        command.lineBreakMode = .byTruncatingMiddle
        command.frame = NSRect(x: 0, y: 0, width: 460, height: 18)
        alert.accessoryView = command
        alert.addButton(withTitle: "Turn On")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't show this again"
        let agreed = alert.runModal() == .alertFirstButtonReturn
        // Only when they said YES. Ticking the box and then cancelling is not
        // consent to skip the explanation next time — it is a cancel.
        if agreed, alert.suppressionButton?.state == .on {
            settings.fanDisclosureSeen = true
        }
        return agreed
    }

    @objc private func disableTapped() {
        // Fan control off is the curve off too: it has nothing to drive.
        curveHost.disable()
        turnFanControlOff()
    }

    /// Fan control off: the fans handed back, the helper let go of, the switch cleared. The curve is dealt with by the
    /// caller. Also what switching the curve off does when the curve was what turned fan control on.
    private func turnFanControlOff() {
        settings.fanCurveStartedFanControl = false
        // Release before disconnecting rather than relying on the dead man's
        // switch: the user asked for this one, so it should be reported.
        perform(session.apply(.release))
        settings.fanControlEnabled = false
        session.enabled = false
        endPolling()
        // Closes the socket only if Charge Control is not holding it; the
        // release above has already handed the fans back either way.
        link.release(.fans)
        seenResets = link.resets
        session.helperBecame(.absent)
        render()
    }

    @objc private func copyCommandTapped() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.startCommand(), forType: .string)
    }

    // ── Installing ──────────────────────────────────────────────────────────

    /// The helper inside this bundle — what would be copied to /Library.
    ///
    /// nil for a bare `swift build` binary, which has no bundle and signs under
    /// an identifier the daemon would not accept. The install refuses those too,
    /// with a message; this just keeps the button off the strip.
    /// The helper this app SHIPS, as a URL — for comparing against the one
    /// installed as root. See `FanDaemon.installedBuildMatchesBundle`.
    private func bundledHelperURL() -> URL? {
        Self.bundledHelper().map { URL(fileURLWithPath: $0) }
    }

    private static func bundledHelper() -> String? {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return nil }
        return bundle.appendingPathComponent("Contents/MacOS/AnodeHelper").path
    }

    /// What an install reaches outside the app: the helper in this bundle, the confirmation, and the system's
    /// authorisation (which then runs the install as root). The real ones except in tests, which must never put up
    /// a dialog or run anything as root.
    struct InstallSteps {
        var bundledHelper: () -> String?
        var confirm: (_ helper: String, _ origin: InstallOrigin) -> Bool
        /// Blocking; called off the main thread.
        var authorise: (_ command: String, _ prompt: String) -> FanElevation.Result

        static let real = InstallSteps(
            bundledHelper: { FanControlPanel.bundledHelper() },
            confirm: { helper, origin in
                FanControlPanel.installAlert(helper: helper, origin: origin).runModal() == .alertFirstButtonReturn
            },
            authorise: { FanElevation.run(command: $0, prompt: $1) })
    }

    static let authorisationOnScreenText = "Finish the authorisation already on screen."
    static let notBundledInstallText = "Only a bundled build can be installed. Run ./build-app.sh "
        + "and open ~/Applications/Anode.app."
    static let waitingText = "Waiting for authorisation\u{2026}"
    static let cancelledText = "Cancelled \u{2014} nothing was changed."
    static let installedForChargeControlText = "The Anode helper is installed. " + HelperVocabulary.whatItIsFor
        + " Fan control is as it was."
    /// The same from Ultra Low Power Mode's section, where fan control is not the subject.
    static let installedForUltraLowPowerText = "The Anode helper is installed. " + HelperVocabulary.whatItIsFor
        + " Low Power Mode will be switched on the next time Ultra Low Power Mode starts."
    /// An install started from Charge Control that failed, as Charge Control says it: the strip shows the reason
    /// alone, under its own button; the section names what did not happen.
    static func notInstalledText(_ why: String) -> String { "The Anode helper was not installed: \(why)" }

    /// Where an install was started.
    enum InstallOrigin {
        /// This strip's own button.
        case fansTab
        /// Charge Control's "Install Anode Helper…" in Beta Features.
        case chargeControl
        /// Ultra Low Power Mode's "Install Anode Helper…" in Beta Features.
        case ultraLowPower
        /// Nobody pressed a button: the first launch of a newly installed Anode offers the helper (`HelperOfferAtLaunch`).
        case afterInstall
        /// The same after an update, when the helper installed speaks less than this build.
        case afterUpdate

        /// What is being offered when nobody asked, nil for the buttons.
        var offer: HelperOffer? {
            switch self {
            case .afterInstall: return .install
            case .afterUpdate: return .update
            case .fansTab, .chargeControl, .ultraLowPower: return nil
            }
        }
    }

    /// Whether this build carries a helper it can install (a bare `swift build` binary does not).
    static var helperIsBundled: Bool { bundledHelper() != nil }

    /// What the strip, and whoever started it, is told when an install has finished.
    static func installedText(from origin: InstallOrigin) -> String {
        switch origin {
        case .fansTab:
            return "Fan control is installed and ON. Drag a slider or press ❄︎ to "
                + "take a fan. It keeps working after you rebuild and after a "
                + "reboot, with no more prompts."
        case .chargeControl:
            return installedForChargeControlText
        case .ultraLowPower:
            return installedForUltraLowPowerText
        case .afterInstall:
            return HelperOfferNotice.finished(.install)
        case .afterUpdate:
            return HelperOfferNotice.finished(.update)
        }
    }

    /// The install flow for a caller outside the Fans tab: Charge Control's "Install Anode Helper…" in Beta Features, or
    /// Ultra Low Power Mode's (`origin`).
    /// The same confirmation and authorisation as this strip's own button. What it says, it says on this strip and
    /// to `report` (on the main thread), because the caller cannot see this strip: that it is waiting, that a dialog
    /// is already up, that this is not a bundled build, and how it ended. A "no" to the confirmation says nothing.
    func installHelper(report: @escaping (String) -> Void, from origin: InstallOrigin = .chargeControl) {
        install(from: origin, report: report)
    }

    @objc private func installTapped() { install(from: .fansTab) }

    private func install(from origin: InstallOrigin, report: ((String) -> Void)? = nil) {
        func tell(_ text: String) {
            say(text)
            report?(text)
        }
        guard !elevating else { return tell(Self.authorisationOnScreenText) }
        guard let helper = installSteps.bundledHelper() else { return tell(Self.notBundledInstallText) }
        guard installSteps.confirm(helper, origin) else { return }
        // Replacing a helper that was already there is an update, not a first install: it must not change whether fan
        // control is on.
        let replacing = installed
        let done = Self.installedText(from: origin)
        elevate(command: FanElevation.installCommand(helper: helper, ownerUID: getuid()),
                prompt: FanElevation.installPrompt,
                waiting: Self.waitingText,
                done: done,
                report: report,
                onSuccess: { panel in panel.installSucceeded(from: origin, replacing: replacing) })
    }

    /// What a finished install does besides installing. Internal for the tests.
    ///
    /// From Charge Control, nothing: that install was asked for to set limits and discharge, and fan control stays
    /// as it was.
    ///
    /// An update (`replacing`: a helper was already installed) changes nothing about fan control either way.
    func installSucceeded(from origin: InstallOrigin, replacing: Bool = false) {
        // A curve that was waiting for the helper (missing, or too old) looks again, whoever installed it.
        defer { helperBuildIsStaleCache = nil; curveHost.retry(); render() }
        guard origin == .fansTab, !replacing else { return }
        // From this strip, installing IS the request for fan control. Nobody
        // authorises a root helper for a feature they then want left off, and
        // leaving it off here was a dead end: the strip said "Fan control is
        // installed", the setting stayed false, so `upkeep` never connected,
        // launchd was never contacted, the helper never started, and the fans
        // sat at 0 with nothing to say why.
        settings.fanControlEnabled = true
        session.enabled = true
    }

    @objc private func uninstallTapped() { uninstallHelper() }

    /// The "Uninstall Anode Helper…" button. Internal for the tests.
    func uninstallHelper() {
        guard !elevating else { return say(Self.authorisationOnScreenText) }
        guard let helper = installSteps.bundledHelper() else {
            return say("Only a bundled build can uninstall. Run "
                     + "`sudo <Anode.app>/Contents/MacOS/AnodeHelper --uninstall`.")
        }
        // The uninstall reconnects the charger, and fails when it cannot (`FanElevation.uninstallEnd`): one that
        // finished settles a discharge's end Charge Control could not confirm, with no helper left to ask.
        elevate(command: FanElevation.uninstallCommand(helper: helper),
                prompt: FanElevation.uninstallPrompt,
                waiting: Self.waitingText,
                done: FanElevation.uninstallDone,
                doneFrom: FanElevation.uninstallDone(helperOutput:),
                finishedBeforeResume: helperUninstalled)
    }

    /// One authorisation dialog, off the main thread.
    ///
    /// Off the main thread because the dialog is modal to the process that raised
    /// it and the user may take a minute over it — on the main thread that is a
    /// frozen window. The link is dropped first: an uninstall stops the daemon
    /// under our open socket, and reconnecting from a stale fd would look to a
    /// surviving helper like a second client. The socket is shared with Charge
    /// Control, so it is closed for both and held shut until the dialog is
    /// answered (`suspend`/`resume`).
    ///
    /// `report`, when given, hears what the strip says: the waiting line, then how it ended. It hears the end even
    /// if this strip has gone meanwhile. `finishedBeforeResume` runs when the command finished, before the shared
    /// connection is opened again, even if this strip has gone.
    private func elevate(command: String, prompt: String, waiting: String, done: String,
                         doneFrom: ((String) -> String)? = nil,
                         report: ((String) -> Void)? = nil,
                         onSuccess: ((FanControlPanel) -> Void)? = nil,
                         finishedBeforeResume: (() -> Void)? = nil) {
        elevating = true
        say(waiting)
        report?(waiting)
        render()
        let link = self.link
        link.release(.fans)
        link.suspend()
        seenResets = link.resets
        session.helperBecame(.absent)
        let authorise = installSteps.authorise
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = authorise(command, prompt)
            DispatchQueue.main.async {
                // First, so nothing greets the helper (or finds it gone)
                // before what the command settled is settled.
                if case .done = result { finishedBeforeResume?() }
                // Whatever became of the strip: a suspended link would keep
                // Charge Control off the helper for good.
                link.resume()
                guard let self else {
                    report?(Self.outcome(result, done: done, doneFrom: doneFrom, forReport: true))
                    return
                }
                self.elevating = false
                self.installed = FanDaemon.isInstalled()
                self.daemonVersion = nil
                if case .done = result { onSuccess?(self) }
                self.say(Self.outcome(result, done: done, doneFrom: doneFrom, forReport: false))
                report?(Self.outcome(result, done: done, doneFrom: doneFrom, forReport: true))
                // The daemon launchd just started needs a moment to bind; the
                // ordinary reconnect poll picks it up on the next tick.
                self.lastConnectAttempt = .distantPast
                self.render()
            }
        }
    }

    /// How an authorisation ended, in words: on this strip, or to the caller that started it elsewhere.
    private static func outcome(_ result: FanElevation.Result, done: String, doneFrom: ((String) -> String)?,
                                forReport: Bool) -> String {
        switch result {
        case .done(let output):
            // What the command printed, when what the strip says depends on it (the uninstall and the charger).
            return doneFrom?(output) ?? done
        case .cancelled:
            // A refused authorisation is an answer, not a failure. Nothing
            // was written and nothing needs undoing.
            return cancelledText
        case .failed(let why):
            return forReport ? notInstalledText(why) : why
        }
    }

    /// The disclosure, shown before the system's own dialog (`InstallSteps.real`). See the note at the top of this
    /// file: the objection to a password box is that it names nothing, so this names everything.
    ///
    /// The confirmation, built and not shown. Internal for the tests.
    static func installAlert(helper: String, origin: InstallOrigin) -> NSAlert {
        let alert = NSAlert()
        // Offered at launch, with nobody having pressed anything: the notice says why now, and "Not Now" is an answer.
        if let offer = origin.offer {
            alert.messageText = HelperOfferNotice.title(offer)
            alert.informativeText = HelperOfferNotice.text(offer)
            alert.addButton(withTitle: HelperOfferNotice.button(offer))
            alert.addButton(withTitle: HelperOfferNotice.notNow)
            // No logo beside three paragraphs: the text takes the whole width (`AlertWithoutIcon`).
            AlertWithoutIcon.apply(to: alert)
            return alert
        }
        // From Charge Control it is the same helper, asked for something other than fans; the body below lists
        // everything it can do.
        alert.messageText = "Install the Anode helper?"
        // The whole disclosure is long (it names everything the helper can do), and as the alert's own text it made the
        // dialog taller than a laptop screen, with Install and Cancel below the edge. So it is read in a box that
        // scrolls, above the command, and the line here says where to look. Still all of it, still before the
        // password: `disclosureText(of:)` is what the tests read.
        alert.informativeText = "This installs the Anode helper, which then runs as root. Read what that means below, "
                              + "then choose Install; macOS asks for your password once."
        alert.accessoryView = DisclosureAccessory(
            disclosure: FanElevation.installDisclosure,   // In PowerKit so a test holds it to the helper's whole vocabulary.
            command: FanElevation.installCommand(helper: helper, ownerUID: getuid()))
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        AlertWithoutIcon.apply(to: alert)
        return alert
    }

    /// Everything the person is told before installing: the alert's own line and the disclosure in its box. For tests.
    static func disclosureText(of alert: NSAlert) -> String {
        alert.informativeText + "\n" + ((alert.accessoryView as? DisclosureAccessory)?.disclosure ?? "")
    }

    // ── Rendering ───────────────────────────────────────────────────────────

    private func render() {
        // Only where the choice exists. One fan has nothing to sync, and fans
        // with no speed in common cannot share a knob — offering the switch there
        // would be a control that does nothing when you press it.
        let usable = fans.filter { $0.maxRPM > $0.minRPM && $0.minRPM > 0 }
        syncToggle.isHidden = !installed || usable.count < 2 || FanGauge.sharedLimits(usable.map {
            FanPolicy.Limits(minRPM: $0.minRPM, maxRPM: $0.maxRPM)
        }) == nil
        syncToggle.state = settings.fanSyncEnabled ? .on : .off
        syncToggle.contentTintColor = Palette.dim

        // NO CONTROL INTERFACE WITHOUT THE HELPER.
        //
        // Not a disabled one, and not a read-only bar either — both were tried.
        // A row of sliders is a control surface, and with nothing behind it the
        // only honest amount to show is none: the Fans tab already reports every
        // fan's speed above this strip, so the rows were carrying no reading that
        // is lost by removing them. What is left in this state is a sentence
        // saying macOS is in charge and the button that changes that.
        // While the curve is on it owns the fans, and the manual sliders are not shown: one at a time.
        rebuildFanRows(installed && curveHost.controller == nil ? fans : [])

        switch session.mode {
        case .off:
            // Whether there ARE sliders depends on the helper, so the sentence
            // has to follow. "Take one to turn it on" was an instruction that did
            // nothing on a machine with no helper — which is the machine most
            // likely to be reading it — and a later draft promised "bars" that
            // the same change had just removed. A caption describing controls
            // that are not on screen is worse than no caption.
            statusLabel.stringValue = installed
                ? "Fan control is off — macOS is deciding. "
                + "The sliders are live readings; take one to turn it on."
                : "Fan control is off — macOS is deciding. Install the Anode "
                + "helper to take control of the fans."
            // The orphan warning belongs HERE, in the state that offers to
            // install. The first version put it in a branch that requires the new
            // daemon to be installed already — which is precisely the machine that
            // does not need telling. Reported as the app simply asking to install
            // the Anode helper, with no sign it had noticed the old one.
            hintField.stringValue = FanDaemon.orphanNote ?? ""
            // NO "Turn On Fan Control" button. It did exactly what grabbing a
            // slider does — same sheet, same setting, and `gesture()` then
            // applies the grab you actually made — so it was a second path to
            // one toggle, and the caption above already names the first one.
            // Worse, it read like it did something to the fans when all it does
            // is make the controls live.
            //
            // What is left here is the install button, from `withInstall`, which
            // is the one thing this state should be offering: it is SETUP, and
            // this is the state a machine that has never used fan control is in.
            setButtons([])

        case .automatic:
            if case .connected(let count) = session.helper {
                statusLabel.stringValue = count == 0
                    ? "Anode helper connected, but it found no fan it can control."
                    : "Anode helper connected. No fan is held — macOS is still deciding. "
                    + "Take a slider or press ❄︎ to change that."
                hintField.stringValue = [installed ? FanDaemon.summary(daemonState) : nil,
                                         FanDaemon.staleInstallNote(bundled: bundledHelperURL())]
                    .compactMap { $0 }.joined(separator: " ")
                setButtons([("Turn Off", #selector(disableTapped))])
            } else if installed {
                // The plist is there and nothing answered. launchd should have
                // started it, so this is a fault and not a state to wait in.
                // The orphan note rides WITH the status rather than replacing it:
                // "not installed" is still true and still the thing being
                // reported; the leftover root daemon is an extra fact about the
                // machine, and this is the one place a user is about to install a
                // second one.
                statusLabel.stringValue = [FanDaemon.summary(daemonState),
                                           FanDaemon.orphanNote,
                                           FanDaemon.staleInstallNote(bundled: bundledHelperURL())]
                    .compactMap { $0 }.joined(separator: " ")
                hintField.stringValue = ""
                setButtons([("Turn Off", #selector(disableTapped))])
            } else {
                statusLabel.stringValue = "Fan control is on and macOS is deciding. "
                                        + "Install the Anode helper to take control of a fan."
                // Same reason: this is the other state that leads to an install.
                hintField.stringValue = FanDaemon.orphanNote ?? Self.startCommand()
                setButtons([("Copy Start Command", #selector(copyCommandTapped)),
                            ("Turn Off", #selector(disableTapped))])
            }

        case .starting:
            statusLabel.stringValue = "Waiting for the Anode helper — a Terminal window is open. "
                                    + "Read the command, authenticate, and this connects on its own."
            hintField.stringValue = Self.startCommand()
            // An authorisation is already on screen; a second one to install
            // would be two password boxes for one intention. And one button, not
            // two: ✕ now switches fan control off, so "Cancel" and "Turn Off"
            // became the same button under two labels.
            setButtons([("Cancel", #selector(releaseTapped))], offeringInstall: false)

        case .manual(let count):
            statusLabel.stringValue = count == 1
                ? "1 fan under manual control. ✕ hands them all back."
                : "\(count) fans under manual control. ✕ hands them all back."
            hintField.stringValue = ""
            // Fans are held right now. Handing them back comes first; changing
            // what runs as root while they are pinned does not belong here.
            //
            // "Return to Automatic" is gone: it did what ✕ does, and what "Turn
            // Off" does, and the difference between the three was the confusing
            // middle state rather than a capability anyone wanted.
            setButtons([("Turn Off", #selector(disableTapped))], offeringInstall: false)

        case .blocked(let why):
            statusLabel.stringValue = "The Anode helper refused this app: \(why)"
            // THE SESSION-HELPER COMMAND IS WRONG ADVICE ON AN INSTALLED
            // MACHINE. `AnodeHelper` with no arguments refuses to start at all
            // while a daemon is installed — it would unlink launchd's socket and
            // bind its own, so it exits instead — which made this the one state
            // that printed a line guaranteed not to work for the user reading
            // it. Installed, the way out of a blocked daemon is to replace it
            // with this build, which is the button `withInstall` already offers.
            //
            // "Reinstall" rather than `withInstall`'s button, which offers only
            // Uninstall once something is installed. Two other places already
            // tell the user to install it again — `staleInstallNote` and the
            // `installedButOlder` summary — and until now neither of them had a
            // button anywhere behind the instruction. It runs the same
            // authorisation as Install; the installer boots the job out and
            // bootstraps it again, so it is the one action that replaces a
            // daemon that will not serve.
            if installed {
                hintField.stringValue = "The daemon running as root is not serving this "
                                      + "app. Reinstall it to replace it with this build."
                setButtons([("Reinstall Anode Helper…", #selector(installTapped)),
                            ("Turn Off", #selector(disableTapped))],
                           offeringInstall: false)
            } else {
                hintField.stringValue = Self.startCommand()
                setButtons([("Copy Start Command", #selector(copyCommandTapped)),
                            ("Turn Off", #selector(disableTapped))])
            }
        }

        if curveHost.controller != nil {
            statusLabel.stringValue = curveHost.state.isHolding
                ? "Anode is holding a temperature. Take a slider in the Hardware tab, or switch the hold off, to go manual."
                : curveHost.state.words(targetC: settings.fanHold.targetC)
            hintField.stringValue = ""
            if case .unavailable(.helperTooOld) = curveHost.state {
                setButtons([("Update Anode Helper…", #selector(installTapped))], offeringInstall: false)
            } else {
                setButtons([])
            }
        }
        renderCurve(usable: usable)

        if let note, !note.isEmpty { hintField.stringValue = note }
        statusLabel.textColor = Palette.text
        hintField.textColor = Palette.dim
        hintField.isHidden = hintField.stringValue.isEmpty
        onLayoutChanged?()
    }

    /// Put the install (or uninstall) button first, when there is one to offer.
    /// First because it is the one that changes what runs as root, and burying
    /// that at the end of a row would be a strange choice.
    private func withInstall(_ items: [(String, Selector)]) -> [(String, Selector)] {
        switch FanDaemon.button(installed: installed, bundled: Self.bundledHelper() != nil) {
        case .install:   return [("Install Anode Helper…", #selector(installTapped))] + items
        case .uninstall: return [("Uninstall Anode Helper…", #selector(uninstallTapped))] + items
        case .none:      return items
        }
    }

    /// The row index of the one slider that drives every fan. Negative because no
    /// real fan can collide with it, and the strip's maps are keyed by fan index.
    private static let syncedRow = -1

    /// Fans that can actually be driven, and whether one knob can drive them all.
    ///
    /// A fan whose reported range is nonsense gets no row at all. The helper would
    /// refuse the write anyway (`FanPolicy.limitsImplausible`), and a control that
    /// is always refused is worse than none.
    private func drivable(_ fans: [FanInfo]) -> (fans: [FanInfo], shared: FanPolicy.Limits?) {
        let usable = fans.filter { $0.maxRPM > $0.minRPM && $0.minRPM > 0 }
        guard settings.fanSyncEnabled, usable.count > 1 else { return (usable, nil) }
        // Not "sync is on" — sync is on AND these fans have a speed in common. A
        // machine whose fans do not overlap splits the strip back apart on its
        // own rather than offering a knob half of them would refuse.
        return (usable, FanGauge.sharedLimits(usable.map {
            FanPolicy.Limits(minRPM: $0.minRPM, maxRPM: $0.maxRPM)
        }))
    }

    private func rebuildFanRows(_ fans: [FanInfo]) {
        let (usable, shared) = drivable(fans)
        // What the strip should be showing: one row per fan, or the single synced
        // row. Compared against what it IS showing, so toggling sync rebuilds and
        // an unchanged tick does not.
        let wanted = shared == nil ? usable.map(\.index) : [Self.syncedRow]
        guard wanted != fanRows.arrangedSubviews.compactMap({ ($0 as? FanRow)?.index })
        else {
            if let shared { applySyncedReading(usable, shared: shared) }
            else { for f in usable { applyReading(f) } }
            return
        }
        if let shared {
            buildSyncedRow(usable, shared: shared)
            return
        }
        fanRows.arrangedSubviews.forEach {
            fanRows.removeArrangedSubview($0); $0.removeFromSuperview()
        }
        sliders.removeAll(); valueLabels.removeAll()
        boostButtons.removeAll(); releaseButtons.removeAll()
        for f in usable {
            let row = FanRow(index: f.index)
            let slider = GaugeSlider()
            slider.minValue = f.minRPM
            slider.maxValue = f.maxRPM
            slider.doubleValue = f.currentRPM
            slider.target = self
            slider.action = #selector(sliderChanged(_:))
            // Fires on mouse-up, not on every pixel: one privileged round trip
            // per gesture rather than hundreds per drag.
            slider.isContinuous = false
            slider.tag = f.index
            slider.controlSize = .small
            let name = NSTextField(labelWithString: "Fan \(f.index + 1)")
            name.font = Palette.Font.sans(11.5)
            name.textColor = Palette.dim
            let value = NSTextField(labelWithString: "")
            value.font = Palette.Font.mono(11)
            value.textColor = Palette.text
            value.alignment = .right

            let boost = symbolButton("snowflake", fallback: "❄︎",
                                     action: #selector(boostTapped(_:)))
            boost.tag = f.index
            boost.contentTintColor = Palette.blue
            boost.toolTip = "Run fan \(f.index + 1) flat out (100% of its reported range). "
                          + "Starts the Anode helper first if it is not running."
            boost.setAccessibilityLabel("Set fan \(f.index + 1) to full speed")

            let stop = symbolButton("xmark", fallback: "✕",
                                    action: #selector(releaseTapped))
            stop.tag = f.index
            stop.contentTintColor = Palette.critical
            // Says "every fan" because that is what it does. The helper's only
            // fan commands are "set one fan" and "release the fans" —
            // there is no per-fan release, and inventing one by writing a single
            // fan its minimum would PIN it there, quietly, which is the exact
            // failure this button exists to undo.
            stop.toolTip = "Return every fan to automatic control"
            stop.setAccessibilityLabel("Return every fan to automatic control")

            row.install(name: name, slider: slider, value: value, boost: boost, stop: stop)
            fanRows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: fanRows.widthAnchor).isActive = true
            sliders[f.index] = slider
            valueLabels[f.index] = value
            boostButtons[f.index] = boost
            releaseButtons[f.index] = stop
            applyReading(f)
        }
    }

    /// One row, one knob, every fan.
    ///
    /// Deliberately the same five controls in the same places as a fan's own row,
    /// so toggling sync changes how many rows there are and nothing else about
    /// how the strip works.
    private func buildSyncedRow(_ usable: [FanInfo], shared: FanPolicy.Limits) {
        fanRows.arrangedSubviews.forEach {
            fanRows.removeArrangedSubview($0); $0.removeFromSuperview()
        }
        sliders.removeAll(); valueLabels.removeAll()
        boostButtons.removeAll(); releaseButtons.removeAll()

        let row = FanRow(index: Self.syncedRow)
        let slider = GaugeSlider()
        slider.minValue = shared.minRPM
        slider.maxValue = shared.maxRPM
        slider.target = self
        slider.action = #selector(syncSliderChanged(_:))
        slider.isContinuous = false
        slider.controlSize = .small

        let name = NSTextField(labelWithString: "All fans")
        name.font = Palette.Font.sans(11.5)
        name.textColor = Palette.dim
        let value = NSTextField(labelWithString: "")
        value.font = Palette.Font.mono(11)
        value.textColor = Palette.text
        value.alignment = .right

        let boost = symbolButton("snowflake", fallback: "❄︎",
                                 action: #selector(syncBoostTapped))
        boost.contentTintColor = Palette.blue
        // Each fan's OWN maximum, not the shared one. "Flat out" means flat out,
        // and a fan that can do 7826 should not be held to a slower fan's ceiling
        // just because the strip is showing one knob.
        boost.toolTip = "Run every fan flat out, each at its own reported maximum"
        boost.setAccessibilityLabel("Set every fan to full speed")

        let stop = symbolButton("xmark", fallback: "✕", action: #selector(releaseTapped))
        stop.contentTintColor = Palette.critical
        stop.toolTip = "Turn fan control off and hand every fan back to macOS"
        stop.setAccessibilityLabel("Turn fan control off")

        row.install(name: name, slider: slider, value: value, boost: boost, stop: stop)
        fanRows.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: fanRows.widthAnchor).isActive = true
        sliders[Self.syncedRow] = slider
        valueLabels[Self.syncedRow] = value
        boostButtons[Self.syncedRow] = boost
        releaseButtons[Self.syncedRow] = stop
        applySyncedReading(usable, shared: shared)
    }

    private func applySyncedReading(_ usable: [FanInfo], shared: FanPolicy.Limits) {
        guard let slider = sliders[Self.syncedRow],
              let label = valueLabels[Self.syncedRow] else { return }
        // What every fan was asked for, when they agree. They can disagree — a
        // drag under sync sets them all, but a fan can be refused on its own — and
        // a knob showing one of two different numbers would be a claim the strip
        // cannot back up.
        // `pendingWish` first, for the same reason the per-fan reading does it:
        // while the consent sheet is up it is the only record of the drag, and the
        // session has none yet by design.
        let asked = usable.map { pendingWish[$0.index] ?? session.asked($0.index) }
        let agreed: Double? = {
            guard let first = asked.first ?? nil, asked.allSatisfy({ $0 == first }) else { return nil }
            return first
        }()
        if !slider.isTracking {
            slider.minValue = shared.minRPM
            slider.maxValue = shared.maxRPM
            // The fastest fan, when nothing has been asked for. A knob parked at
            // the slowest would read as "everything is idle" on a machine where
            // one fan is working.
            let current = usable.map(\.currentRPM).filter(\.isFinite).max() ?? 0
            slider.doubleValue = FanGauge.knobRPM(current: current, asked: agreed, limits: shared)
        }
        label.stringValue = FanGauge.syncedReadout(currents: usable.map(\.currentRPM),
                                                   asked: agreed)

        let driving = usable.contains { session.asked($0.index) != nil }
        let held = usable.contains { session.held[$0.index] != nil }
        slider.alphaValue = !driving ? 0.45 : (held ? 1 : 0.7)
        label.textColor = driving ? Palette.text : Palette.dim

        let canRelease = session.isDriving || session.mode == .starting
        if let stop = releaseButtons[Self.syncedRow] {
            stop.alphaValue = canRelease ? 1 : 0.25
            stop.isEnabled = canRelease
        }
    }

    @objc private func syncToggled() {
        // A view preference. It releases nothing and asks the helper for nothing:
        // the fans stay exactly where they are and the strip redraws around them.
        settings.fanSyncEnabled = syncToggle.state == .on
        render()
    }

    /// One drag, every fan. The enable check runs ONCE for the whole gesture —
    /// per-fan it would put a confirmation sheet on screen for each fan the
    /// machine has, and a cancel would then be asked again for the next one.
    @objc private func syncSliderChanged(_ sender: NSSlider) {
        // READ NOW, not inside the closure. THE BUG, and it explains the shape of
        // the report exactly: one drag to turn fan control on, a second to
        // actually set a speed.
        //
        // `applyToEveryFan` asks for consent and only then builds a gesture per
        // fan. Reading `sender.doubleValue` in that closure reads it AFTERWARDS —
        // and turning the setting on notifies the app, which refreshes the pane,
        // which re-renders this strip from a session that has no request in it
        // yet, which puts the knob back to the live reading. The closure then
        // faithfully carried that reading. The first drag really did set the fans:
        // to the speed they were already at.
        //
        // The per-fan slider never had this — it evaluates the value at the call
        // site — which is why the bug tracked the synced knob and survived the two
        // fixes aimed at holding the value across the sheet.
        let rpm = sender.doubleValue
        applyToEveryFan { FanSession.Gesture.setSpeed(index: $0.index, rpm: rpm,
                                                      limits: .init(minRPM: $0.minRPM,
                                                                    maxRPM: $0.maxRPM)) }
    }

    @objc private func syncBoostTapped() {
        applyToEveryFan { FanSession.Gesture.fullSpeed(index: $0.index,
                                                       limits: .init(minRPM: $0.minRPM,
                                                                     maxRPM: $0.maxRPM)) }
    }

    private func applyToEveryFan(_ make: (FanInfo) -> FanSession.Gesture) {
        let usable = drivable(fans).fans
        guard !usable.isEmpty else { return }
        // THE SAME HOLD THE PER-FAN PATH DOES, and this is the path a two-fan
        // machine actually uses: sync is on by default, so its knob is the one
        // most people drag. The first fix patched `gesture` and this route never
        // goes through it — reported as the knob still returning to the old rpm.
        for f in usable {
            wanted(from: make(f)).map { pendingWish[$0.index] = $0.rpm }
        }
        let agreed = ensureFanControlIsOn()
        pendingWish.removeAll()
        guard agreed else { return render() }
        curveStepsAside()
        for f in usable { perform(session.apply(make(f))) }
    }

    private func applyReading(_ f: FanInfo) {
        guard let slider = sliders[f.index], let label = valueLabels[f.index] else { return }
        let limits = FanPolicy.Limits(minRPM: f.minRPM, maxRPM: f.maxRPM)
        // `pendingWish` first: during the consent sheet it is the only record of
        // what the user asked for, and the session has none yet by design.
        let asked = pendingWish[f.index] ?? session.asked(f.index)
        // Never under a hand that is dragging it. The reading beside it still
        // updates — that is the number the user is aiming with.
        if !slider.isTracking {
            slider.minValue = f.minRPM
            slider.maxValue = f.maxRPM
            slider.doubleValue = FanGauge.knobRPM(current: f.currentRPM, asked: asked,
                                                  limits: limits)
        }
        label.stringValue = FanGauge.readout(current: f.currentRPM, asked: asked)

        // Faded, not disabled. A disabled slider cannot be grabbed, and grabbing
        // it is how a user asks for control in the first place. These rows only
        // exist once the helper does, so the grab always reaches a consent sheet
        // and never an installation.
        slider.alphaValue = asked == nil ? 0.45 : (session.held[f.index] == nil ? 0.7 : 1)
        label.textColor = asked == nil ? Palette.dim : Palette.text

        let canRelease = session.isDriving || session.mode == .starting
        if let stop = releaseButtons[f.index] {
            stop.isEnabled = canRelease
            stop.alphaValue = canRelease ? 1 : 0.25
        }
        boostButtons[f.index]?.alphaValue = session.held[f.index] == nil ? 0.85 : 1
    }

    private func symbolButton(_ symbol: String, fallback: String, action: Selector) -> NSButton {
        let button = NSButton(title: "", target: self, action: action)
        button.bezelStyle = .inline
        button.isBordered = false
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            image.isTemplate = true
            button.image = image.withSymbolConfiguration(
                .init(pointSize: 12, weight: .semibold)) ?? image
            button.imagePosition = .imageOnly
        } else {
            // Older systems, or a symbol Apple renames out from under us. A glyph
            // is not as tidy but it is still a button that says what it does.
            button.title = fallback
            button.font = Palette.Font.sans(13)
        }
        return button
    }

    /// Set the button row, offering the install/uninstall button unless a state
    /// explicitly says not to.
    ///
    /// Opt-OUT, not opt-in. This was opt-in, and the one state that forgot to opt
    /// in was `.off` — the state a fresh install starts in, and the only one the
    /// button really matters in. A default that has to be remembered in every
    /// branch is a default that will be missed in one of them, and the miss is
    /// invisible: the code reads fine and the button is simply not there.
    private func setButtons(_ items: [(String, Selector)],
                            offeringInstall: Bool = true) {
        let items = offeringInstall ? withInstall(items) : items
        let titles = items.map(\.0)
        guard titles != buttonRow.arrangedSubviews.compactMap({ ($0 as? NSButton)?.title }) else {
            return
        }
        buttonRow.arrangedSubviews.forEach {
            buttonRow.removeArrangedSubview($0); $0.removeFromSuperview()
        }
        for (title, action) in items {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = Palette.Font.sans(11)
            buttonRow.addArrangedSubview(b)
        }
        buttonRow.addArrangedSubview(NSView())   // pushes the buttons to the left
    }

    // ── Chrome ──────────────────────────────────────────────────────────────

    private func build() {
        statusLabel.font = Palette.Font.sans(11.5)
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2
        hintField.font = Palette.Font.mono(10.5)
        hintField.lineBreakMode = .byTruncatingMiddle
        // Selectable, so the command can be copied by hand as well as by button.
        hintField.isSelectable = true

        syncToggle.setButtonType(.switch)
        syncToggle.title = "Sync fans"
        syncToggle.font = Palette.Font.sans(11)
        syncToggle.target = self
        syncToggle.action = #selector(syncToggled)
        syncToggle.toolTip = "Drive every fan from one slider. "
                           + "Off gives each fan its own."

        fanRows.orientation = .vertical
        fanRows.alignment = .leading
        fanRows.spacing = 4
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 8

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        buildCurveBlock()
        for v in [statusLabel, hintField, syncToggle, fanRows, buttonRow, curveBlock] as [NSView] {
            stack.addArrangedSubview(v)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            fanRows.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttonRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            curveBlock.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    // ── The fan curve ───────────────────────────────────────────────────────

    private func buildCurveBlock() {
        curveToggle.setButtonType(.switch)
        curveToggle.title = "Hold a temperature"
        curveToggle.font = Palette.Font.sans(11.5)
        curveToggle.target = self
        curveToggle.action = #selector(curveToggled)
        curveToggle.toolTip = "The fans work to keep the chip at the temperature you choose. "
                            + "If Anode quits, freezes or cannot read the temperature, macOS takes the fans back."

        curveStatus.font = Palette.Font.sans(11)
        curveStatus.textColor = Palette.dim
        curveStatus.maximumNumberOfLines = 6

        for sensor in FanCurveSensor.allCases { curveSensorPopup.addItem(withTitle: sensor.title) }
        curveSensorPopup.controlSize = .small
        curveSensorPopup.font = Palette.Font.sans(11)
        curveSensorPopup.target = self
        curveSensorPopup.action = #selector(curveSensorChosen)

        curveUpdateButton.title = "Update Anode Helper…"
        curveUpdateButton.bezelStyle = .rounded
        curveUpdateButton.controlSize = .small
        curveUpdateButton.font = Palette.Font.sans(11)
        curveUpdateButton.target = self
        curveUpdateButton.action = #selector(installTapped)
        curveUpdateButton.isHidden = true

        holdTargetSlider.numberOfTickMarks = Int(FanHold.targetRange.upperBound - FanHold.targetRange.lowerBound) + 1
        holdTargetSlider.allowsTickMarkValuesOnly = true
        holdTargetSlider.controlSize = .small
        holdTargetSlider.target = self
        holdTargetSlider.action = #selector(holdChanged)
        holdTargetValue.font = Palette.Font.sans(11)
        holdTargetValue.textColor = Palette.text
        holdMaxSlider.allowsTickMarkValuesOnly = true
        holdMaxSlider.controlSize = .small
        holdMaxSlider.target = self
        holdMaxSlider.action = #selector(holdChanged)
        holdMaxValue.font = Palette.Font.sans(11)
        holdMaxValue.textColor = Palette.text
        holdAggressivenessControl.segmentStyle = .rounded
        holdAggressivenessControl.controlSize = .small
        holdAggressivenessControl.font = Palette.Font.sans(11)
        holdAggressivenessControl.target = self
        holdAggressivenessControl.action = #selector(holdChanged)
        holdNote.font = Palette.Font.sans(11)
        holdNote.textColor = Palette.dim
        holdNote.maximumNumberOfLines = 3
        holdNote.stringValue = "The fans come on one degree over the target and work to keep the chip there, speeding up "
                             + "over time and never in a jump. At the maximum they climb to full speed. Gentle takes its time "
                             + "and lets the chip run a little over; hard reacts at once."

        func caption(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = Palette.Font.sans(11)
            label.textColor = Palette.dim
            return label
        }
        holdTargetRow.setViews([caption("Hold at:"), holdTargetSlider, holdTargetValue], in: .leading)
        holdTargetRow.orientation = .horizontal
        holdTargetRow.spacing = 8
        holdMaxRow.setViews([caption("Full speed at:"), holdMaxSlider, holdMaxValue], in: .leading)
        holdMaxRow.orientation = .horizontal
        holdMaxRow.spacing = 8
        holdAggressivenessRow.setViews([caption("Fight for it:"), holdAggressivenessControl], in: .leading)
        holdAggressivenessRow.orientation = .horizontal
        holdAggressivenessRow.spacing = 8

        let followLabel = NSTextField(labelWithString: "Follow:")
        followLabel.font = Palette.Font.sans(11)
        followLabel.textColor = Palette.dim
        let row = NSStackView(views: [followLabel, curveSensorPopup, NSView()])
        row.orientation = .horizontal
        row.spacing = 8

        curveBlock.orientation = .vertical
        curveBlock.alignment = .leading
        curveBlock.spacing = 6
        for v in [curveToggle, curveStatus, curveUpdateButton, row, holdTargetRow, holdMaxRow,
                  holdAggressivenessRow, holdNote] as [NSView] { curveBlock.addArrangedSubview(v) }
        NSLayoutConstraint.activate([
            row.widthAnchor.constraint(equalTo: curveBlock.widthAnchor),
            holdTargetRow.widthAnchor.constraint(equalTo: curveBlock.widthAnchor),
            holdMaxRow.widthAnchor.constraint(equalTo: curveBlock.widthAnchor),
            holdMaxSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            holdNote.widthAnchor.constraint(equalTo: curveBlock.widthAnchor),
            holdTargetSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            curveStatus.widthAnchor.constraint(equalTo: curveBlock.widthAnchor),
        ])
        curveHost.onStateChange = { [weak self] in self?.render() }
    }

    /// For tests: is the curve's block hidden (no helper, or no fan to drive)?
    var curveBlockIsHidden: Bool { curveBlock.isHidden }
    /// For tests: is the Update Anode Helper button under the curve's status line showing?
    var curveUpdateButtonIsHidden: Bool { curveUpdateButton.isHidden }
    /// For tests: the person's move of the target and the maximum, and choice of how hard.
    func setHold(targetC: Double, aggressiveness: FanHoldAggressiveness, maxC: Double? = nil) {
        holdTargetSlider.doubleValue = targetC
        holdMaxSlider.doubleValue = maxC ?? holdMaxSlider.maxValue
        holdAggressivenessControl.selectedSegment = FanHoldAggressiveness.allCases.firstIndex(of: aggressiveness) ?? 0
        holdChanged()
    }
    /// For tests: the targets and maximum the sliders show.
    var holdSliderValues: (targetC: Double, maxC: Double, targetMax: Double) {
        (holdTargetSlider.doubleValue, holdMaxSlider.doubleValue, holdTargetSlider.maxValue)
    }
    /// For tests: the person's click on the curve switch.
    func setCurve(on: Bool) {
        curveToggle.state = on ? .on : .off
        curveToggled()
    }

    @objc private func curveToggled() {
        if curveToggle.state == .on {
            // The curve needs the helper that ships with this Anode. Not switched on, and nothing started, until it is
            // updated: the status line says so, in red, with the button beside it.
            if helperBuildIsStale {
                curveToggle.state = .off
                say("Update the Anode helper first: the hold needs the one that comes with this version.")
                return render()
            }
            let fanControlWasOn = settings.fanControlEnabled
            guard installed, ensureFanControlIsOn() else {
                curveToggle.state = .off
                return render()
            }
            // Remembered so that switching the curve off puts fan control back as it was: off, when it was off.
            settings.fanCurveStartedFanControl = !fanControlWasOn
            // Whatever the sliders held is handed back first, for real: if the curve then cannot take over (no sensor
            // yet, an old helper) a manual hold must not be left behind with nobody to renew or end it. Fans only
            // where the helper knows how; the old way, which also reconnects a cut charger, where it does not.
            if session.isDriving {
                if case .connected(_, let v) = link.status, HelperConnection.speaksFanLease(version: v) {
                    link.send(.releaseFans) { _ in }
                    session.completed(.releaseFans, ok: true)
                } else {
                    perform(session.apply(.release))
                }
            }
            say(nil)
            curveHost.enable()
        } else {
            curveHost.disable()
            if settings.fanCurveStartedFanControl {
                turnFanControlOff()
                say("The hold is off, and so is fan control. macOS is deciding.")
            } else {
                say("The hold is off. macOS is deciding.")
            }
        }
        render()
    }

    @objc private func curveSensorChosen() {
        let all = FanCurveSensor.allCases
        let i = curveSensorPopup.indexOfSelectedItem
        guard all.indices.contains(i) else { return }
        settings.fanCurveSensor = all[i]
        curveHost.controller?.settingsChanged()
    }

    @objc private func holdChanged() {
        let all = FanHoldAggressiveness.allCases
        let i = holdAggressivenessControl.selectedSegment
        guard all.indices.contains(i) else { return }
        let limit = ChipThermalLimits.fullSpeedByC(chip: FanCurveHost.chipName)
        // A maximum at the chip's own point is stored as "the chip's", so it follows the chip and not a number.
        let maxC: Double? = holdMaxSlider.doubleValue >= limit ? nil : holdMaxSlider.doubleValue
        settings.fanHold = FanHold(targetC: holdTargetSlider.doubleValue, aggressiveness: all[i], maxC: maxC)
        curveHost.controller?.settingsChanged()
        render()
    }

    /// A manual fan write is about to happen: the curve, if it is running, steps aside first.
    private func curveStepsAside() {
        guard curveHost.controller != nil else { return }
        curveHost.noteManualWrite()
        say("The hold was turned off because you took manual control.")
    }

    private func renderCurve(usable: [FanInfo]) {
        let visible = installed && !usable.isEmpty
        curveBlock.isHidden = !visible
        guard visible else { return }
        let on = curveHost.controller != nil
        let limit = ChipThermalLimits.fullSpeedByC(chip: FanCurveHost.chipName)
        curveToggle.state = on ? .on : .off
        let hold = settings.fanHold.conformed(limitC: limit)
        let fullC = hold.maxC(limitC: limit)
        let chipC = curveHost.controller?.followedTemperatureC
        curveStatus.stringValue = on ? curveHost.state.words(targetC: hold.targetC, chipC: chipC)
            : "Fans work to hold the temperature you choose. While this is off, macOS decides."
        curveToggle.title = "Hold a temperature"
        holdMaxSlider.minValue = FanHold.lowestMaxC
        holdMaxSlider.maxValue = max(FanHold.lowestMaxC, limit)
        holdMaxSlider.numberOfTickMarks = Int(holdMaxSlider.maxValue - holdMaxSlider.minValue) + 1
        if holdMaxSlider.doubleValue != fullC { holdMaxSlider.doubleValue = fullC }
        holdMaxValue.stringValue = "\(Int(fullC)) °C"
        holdTargetSlider.minValue = FanHold.targetRange.lowerBound
        holdTargetSlider.maxValue = max(FanHold.targetRange.lowerBound, min(FanHold.targetRange.upperBound,
                                                                           fullC - FanHold.roomBelowLimitC))
        if holdTargetSlider.doubleValue != hold.targetC { holdTargetSlider.doubleValue = hold.targetC }
        holdTargetValue.stringValue = "\(Int(hold.targetC)) °C"
        if let i = FanHoldAggressiveness.allCases.firstIndex(of: hold.aggressiveness),
           holdAggressivenessControl.selectedSegment != i { holdAggressivenessControl.selectedSegment = i }
        // A curve that cannot work says so loudly and offers the fix beside it, not in dim grey with the fix elsewhere.
        var cannotWork = false, needsUpdate = false
        if on, case .unavailable(let why) = curveHost.state { cannotWork = true; needsUpdate = (why == .helperTooOld) }
        // Even with the curve off: a root helper left over from an older build is the one thing that would stop it
        // working, and this is the only place the way to replace it is offered.
        if !on && helperBuildIsStale {
            needsUpdate = true; cannotWork = true
            curveStatus.stringValue = "The installed Anode helper is from an older build of Anode. "
                                    + "Update it (one password) before holding a temperature."
        }
        curveUpdateButton.isHidden = !needsUpdate
        // The safety rules that put the fans at full speed say so, first and in the warning colour: the person should
        // never have to wonder why the fans are loud while the temperature they are holding is nowhere near.
        let protection = on ? curveHost.controller?.protection : nil
        if let protection { curveStatus.stringValue = protection.words + "\n" + curveStatus.stringValue }
        curveStatus.textColor = cannotWork ? Palette.critical : (protection != nil ? Palette.warn : Palette.dim)
        if let i = FanCurveSensor.allCases.firstIndex(of: settings.fanCurveSensor),
           curveSensorPopup.indexOfSelectedItem != i { curveSensorPopup.selectItem(at: i) }
    }

    override func viewDidChangeEffectiveAppearance() {
        statusLabel.textColor = Palette.text
        hintField.textColor = Palette.dim
        for label in valueLabels.values { label.textColor = Palette.text }
        for b in boostButtons.values { b.contentTintColor = Palette.blue }
        for b in releaseButtons.values { b.contentTintColor = Palette.critical }
    }

    private func limits(for index: Int) -> FanPolicy.Limits? {
        guard let f = fans.first(where: { $0.index == index }) else { return nil }
        return FanPolicy.Limits(minRPM: f.minRPM, maxRPM: f.maxRPM)
    }

    /// The exact command that starts the helper for THIS build.
    ///
    /// Derived from where the running binary actually is, because that is the
    /// path the helper will pin and the user is about to read after `sudo`. A
    /// bundled build names the helper inside its own bundle and needs nothing
    /// else; a bare `swift build` binary has no bundle, so the client is named
    /// explicitly — otherwise the helper would refuse to start, which is correct
    /// but unhelpful to print.
    static func startCommand() -> String {
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" {
            return "sudo " + quoted(bundle.appendingPathComponent("Contents/MacOS/AnodeHelper").path)
        }
        let exe = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
            .resolvingSymlinksInPath()
        let helper = exe.deletingLastPathComponent().appendingPathComponent("AnodeHelper")
        return "sudo " + quoted(helper.path) + " --client " + quoted(exe.path)
    }

    /// This project's own checkout path contains a space, so an unquoted command
    /// would be two arguments and the instruction would be wrong for the person
    /// most likely to read it.
    static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A slider that knows when it is being dragged.
    ///
    /// It has to, now that the knob is a live gauge in automatic mode: the sample
    /// tick rewrites the knob from the hardware on every render, and doing that
    /// under a hand that is dragging it would make the control fight the user.
    /// `super.mouseDown` runs AppKit's own tracking loop and returns when the
    /// mouse is let go, so the flag is exact rather than guessed from event state.
    private final class GaugeSlider: NSSlider {
        private(set) var isTracking = false
        override func mouseDown(with event: NSEvent) {
            isTracking = true
            super.mouseDown(with: event)
            isTracking = false
        }
    }

    /// One fan's row: name, slider, reading, ❄︎, ✕.
    private final class FanRow: NSView {
        let index: Int
        init(index: Int) {
            self.index = index
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
        }
        required init?(coder: NSCoder) { fatalError() }

        func install(name: NSView, slider: NSView, value: NSView,
                     boost: NSView, stop: NSView) {
            for v in [name, slider, value, boost, stop] {
                v.translatesAutoresizingMaskIntoConstraints = false
                addSubview(v)
            }
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: 22),
                name.leadingAnchor.constraint(equalTo: leadingAnchor),
                name.centerYAnchor.constraint(equalTo: centerYAnchor),
                name.widthAnchor.constraint(equalToConstant: 46),
                slider.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 8),
                slider.centerYAnchor.constraint(equalTo: centerYAnchor),
                value.leadingAnchor.constraint(equalTo: slider.trailingAnchor, constant: 10),
                value.centerYAnchor.constraint(equalTo: centerYAnchor),
                value.widthAnchor.constraint(equalToConstant: 118),
                boost.leadingAnchor.constraint(equalTo: value.trailingAnchor, constant: 8),
                boost.centerYAnchor.constraint(equalTo: centerYAnchor),
                boost.widthAnchor.constraint(equalToConstant: 20),
                stop.leadingAnchor.constraint(equalTo: boost.trailingAnchor, constant: 4),
                stop.centerYAnchor.constraint(equalTo: centerYAnchor),
                stop.widthAnchor.constraint(equalToConstant: 20),
                stop.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────

/// Opening a Terminal window on the command that starts the helper.
///
/// The script exists so the user reads the path BEFORE `sudo` asks for anything.
/// It is written fresh every time from the running app's own location, so it can
/// never point at a bundle that has moved, and it is opened through
/// LaunchServices rather than Apple events so it needs no Automation permission.
enum FanHelperLaunch {

    enum Outcome: Equatable {
        case openedTerminal(scriptPath: String)
        case failed(String)
    }

    /// In the app's own support directory, not a shared temp dir: a script that
    /// runs `sudo` should not live anywhere another user on the machine could
    /// reach it.
    static var scriptURL: URL {
        let support = AnodeFiles.applicationSupport
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Anode/start-fan-helper.command")
    }

    /// The script, as text. Pure, so what the user is about to be shown can be
    /// asserted in the test suite rather than discovered in a Terminal window.
    ///
    /// `exec` rather than a plain call: ⌃C then reaches the helper directly, and
    /// ⌃C is the documented and only way to stop it.
    static func script(command: String) -> String {
        """
        #!/bin/sh
        # Written by Anode immediately before this window opened, and
        # rewritten every time. Running it by hand does exactly what the app does.

        cat <<'ANODE_END'
        ────────────────────────────────────────────────────────────────────────
         Anode fan control

         The command below runs as ROOT. Anode is not signed with an Apple
         Developer ID, so nothing verifies it before it runs — except you, now,
         reading the path:
        ANODE_END
        printf '\\n   %s\\n\\n' \(FanControlPanel.quoted(command))
        cat <<'ANODE_END'
         It stays in this window. Press ⌃C to stop fan control at any time and
         the fans go back to automatic — as they also do if Anode quits or
         crashes. Press ⌃C now to back out instead.
        ────────────────────────────────────────────────────────────────────────
        ANODE_END

        exec \(command)
        """
    }

    /// Write it and open it. Returns what to tell the user.
    static func start(command: String,
                      open: (URL) -> Int32 = FanHelperLaunch.openInTerminal) -> Outcome {
        let url = scriptURL
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
        } catch {
            return .failed(error.localizedDescription)
        }
        try? fm.removeItem(at: url)
        // Created 0700 in one step rather than written and then chmodded: for the
        // moment in between, a script that runs sudo would be writable at the
        // process umask.
        guard fm.createFile(atPath: url.path,
                            contents: Data(script(command: command).utf8),
                            attributes: [.posixPermissions: 0o700]) else {
            return .failed("could not write \(url.path)")
        }
        guard open(url) == 0 else { return .failed("Terminal would not open") }
        return .openedTerminal(scriptPath: url.path)
    }

    private static func openInTerminal(_ url: URL) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", "Terminal", url.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}


/// The install dialog's long text in a box that scrolls, and under it the exact command that will run as root.
final class DisclosureAccessory: NSView {
    let disclosure: String
    static let width: CGFloat = 460, boxHeight: CGFloat = 260, commandHeight: CGFloat = 18, gap: CGFloat = 8

    init(disclosure: String, command: String) {
        self.disclosure = disclosure
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width,
                                 height: Self.boxHeight + Self.gap + Self.commandHeight))
        let commandField = NSTextField(labelWithString: command)
        commandField.font = Palette.Font.mono(11)
        commandField.isSelectable = true
        commandField.lineBreakMode = .byTruncatingMiddle
        commandField.frame = NSRect(x: 0, y: 0, width: Self.width, height: Self.commandHeight)

        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: Self.commandHeight + Self.gap, width: Self.width, height: Self.boxHeight)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.string = disclosure
            text.isEditable = false
            text.isSelectable = true
            text.font = .systemFont(ofSize: 12)
            text.textColor = NSColor.textColor   // follows the alert's own appearance, as the alert's text does
            text.drawsBackground = false
            text.textContainerInset = NSSize(width: 6, height: 6)
        }
        addSubview(scroll)
        addSubview(commandField)
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }
}
