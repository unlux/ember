import AppKit
import EmberCore

/// Ember's state: whether red is on, how red, and the schedule.
///
/// Schedule rule: Ember acts only when the schedule's answer changes (red
/// starting, an exclusion starting or ending, red ending). A click in
/// between overrides the schedule until its next change.
@MainActor
final class EmberController {
    private enum Key {
        static let red = "redEnabled"
        static let redness = "redness"
        static let followsSchedule = "followsSchedule"
    }

    let config: Config
    private let defaults: UserDefaults
    private let gamma: GammaController
    private let fader: Fader
    private let commands: StateCommandRunner

    private(set) var isRed = false
    private(set) var redness: Double
    private(set) var followsSchedule: Bool
    /// The schedule's answer when last checked; nil forces the next check
    /// to act.
    private var lastScheduledRed: Bool?
    private var watchdog: Timer?
    private var scheduleTimer: Timer?
    private var clockObservers: [NSObjectProtocol] = []

    /// Called after any change, so the menu-bar icon can update.
    var onChange: (() -> Void)?

    init(config: Config, defaults: UserDefaults, gamma: GammaController) {
        self.config = config
        self.defaults = defaults
        self.gamma = gamma
        self.fader = Fader(gamma: gamma)
        self.commands = StateCommandRunner(commands: config.commands)
        defaults.register(defaults: [Key.redness: 1.0, Key.followsSchedule: true])
        redness = defaults.double(forKey: Key.redness)
        followsSchedule = defaults.bool(forKey: Key.followsSchedule)
    }

    func start() {
        if followsSchedule {
            checkSchedule()
        } else if defaults.bool(forKey: Key.red) {
            setRed(true)
        }
        // At launch, run the command for the starting state even when red
        // stays off, so whatever it controls matches the screen.
        commands.report(red: isRed, redness: redness)
        // Every 10 seconds, so an exclusion starts within 10 s of its time.
        // Each check is a few integer comparisons.
        scheduleTimer = repeatingTimer(every: 10, tolerance: 2) { $0.checkSchedule() }

        let center = NotificationCenter.default
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            clockObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.checkSchedule() }
                })
        }
    }

    /// Normal colours right away, for quitting.
    func shutdown() {
        fader.cancel()
        stopWatchdog()
        scheduleTimer?.invalidate()
        gamma.restore()
        commands.reportFinal(red: false, redness: redness)
    }

    func toggle() {
        setRed(!isRed)
    }

    func setRed(_ on: Bool, animated: Bool = true) {
        isRed = on
        defaults.set(on, forKey: Key.red)
        fader.fade(to: on ? .redness(redness) : nil, duration: animated ? config.fadeSeconds : 0)
        if on { startWatchdog() } else { stopWatchdog() }
        commands.report(red: on, redness: redness)
        onChange?()
    }

    /// From the slider. Applies live; moving it while red is off turns red on.
    func setRedness(_ value: Double) {
        redness = min(max(value, 0), 1)
        defaults.set(redness, forKey: Key.redness)
        if isRed {
            fader.cancel()
            gamma.show(.redness(redness))
            commands.report(red: true, redness: redness)
            onChange?()
        } else {
            setRed(true, animated: false)
        }
    }

    /// From scrolling over the menu-bar icon. While red is off the screen
    /// shows no red, so scrolling up turns red on from 0% rather than
    /// jumping to the last redness, and scrolling down does nothing.
    func nudgeRedness(by change: Double) {
        let target = min(max((isRed ? redness : 0) + change, 0), 1)
        guard target != (isRed ? redness : 0) else { return }
        setRedness(target)
    }

    func setFollowsSchedule(_ on: Bool) {
        followsSchedule = on
        defaults.set(on, forKey: Key.followsSchedule)
        lastScheduledRed = nil
        checkSchedule()
        onChange?()
    }

    /// After wake: the clock may have passed a scheduled change while asleep,
    /// the window server may have reset the tables, and a device a `run`
    /// command controls (such as a mouse light) may have lost power.
    func handleWake() {
        checkSchedule()
        gamma.enforce()
        commands.rerun()
    }

    /// The next time the schedule switches red on or off, for the menu.
    func nextScheduledChange() -> Schedule.Change? {
        guard followsSchedule else { return nil }
        return config.schedule.nextChange(after: Date(), calendar: .current)
    }

    private func checkSchedule() {
        guard followsSchedule else { return }
        let scheduled = config.schedule.state(at: Date(), calendar: .current).isRed
        guard scheduled != lastScheduledRed else { return }
        lastScheduledRed = scheduled
        if scheduled != isRed { setRed(scheduled) }
    }

    /// While red is on, check twice a second that every display still shows
    /// it (after sleep, a monitor reconnect, a display glitch, a brightness
    /// app rewriting the table) and put it back if not. Reads only; writes
    /// only on a mismatch. macOS sends no notice when another app changes a
    /// table, so this interval is how long such a change stays on screen.
    private func startWatchdog() {
        stopWatchdog()
        watchdog = repeatingTimer(every: 0.5, tolerance: 0.1) { $0.gamma.enforce() }
    }

    private func stopWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
    }

    /// A main-thread timer that also runs while the menu is open.
    private func repeatingTimer(
        every interval: TimeInterval,
        tolerance: TimeInterval,
        _ action: @escaping @MainActor (EmberController) -> Void
    ) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
