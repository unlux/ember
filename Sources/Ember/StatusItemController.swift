import AppKit
import EmberCore
import ServiceManagement

/// The menu-bar icon and its menu. Left click toggles red; right click or
/// Control-click opens the menu; scrolling over it changes the redness.
@MainActor
final class StatusItemController: NSObject {
    private let controller: EmberController
    private let configProblem: String?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let redItem = NSMenuItem(title: "Red Screen", action: #selector(toggleRed), keyEquivalent: "")
    private let sliderItem = NSMenuItem()
    private lazy var slider = RednessSlider { [weak self] value in self?.controller.setRedness(value) }
    private let scheduleItem = NSMenuItem(
        title: "Follow Schedule", action: #selector(toggleSchedule), keyEquivalent: "")
    private let summaryItem = NSMenuItem()
    private let nextItem = NSMenuItem()
    private let problemItem = NSMenuItem()
    private let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
    private var scrollMonitors: [Any] = []

    init(controller: EmberController, configProblem: String?) {
        self.controller = controller
        self.configProblem = configProblem
        super.init()

        sliderItem.view = slider
        for info in [summaryItem, nextItem, problemItem] {
            info.isEnabled = false
            info.indentationLevel = 1
        }
        if let configProblem {
            // Shown so a broken config.json can't fail silently.
            problemItem.title = "config.json ignored: \(configProblem)"
        }
        problemItem.isHidden = configProblem == nil
        let quitItem = NSMenuItem(title: "Quit Ember", action: #selector(quit), keyEquivalent: "q")
        for menuItem in [redItem, scheduleItem, loginItem, quitItem] { menuItem.target = self }
        menu.items = [
            redItem, sliderItem, .separator(),
            scheduleItem, summaryItem, nextItem, problemItem, .separator(),
            loginItem, quitItem,
        ]

        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        // Scrolling over the icon changes the redness. macOS 27 sends a
        // scroll over the menu bar to the menu bar's own window, not to
        // Ember, so a global monitor (scroll events need no permission)
        // checks whether the pointer is over the icon. The local monitor
        // covers macOS versions that send the scroll to Ember. An event
        // reaches one monitor or the other, never both. Only plain values
        // cross into the main actor; NSEvent isn't Sendable.
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: .scrollWheel,
            handler: { [weak self] event in
                let change = Self.rednessChange(for: event)
                let eventWindow = event.windowNumber
                let handled = MainActor.assumeIsolated {
                    self?.scrolled(change, if: { window, _ in window.windowNumber == eventWindow }) ?? false
                }
                return handled ? nil : event
            })
        {
            scrollMonitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: .scrollWheel,
            handler: { [weak self] event in
                let change = Self.rednessChange(for: event)
                let point = NSEvent.mouseLocation
                MainActor.assumeIsolated {
                    _ = self?.scrolled(change, if: { window, rect in window.convertToScreen(rect).contains(point) })
                }
            })
        {
            scrollMonitors.append(global)
        }
        refresh()
    }

    /// Updates the icon and tooltip. Called by the controller after every
    /// change, including each step of a scroll.
    func refresh() {
        let isRed = controller.isRed
        let percent = Int((controller.redness * 100).rounded())
        let state = isRed ? "red at \(percent)%" : "red off"
        let image = Self.moon(filled: isRed ? controller.redness : 0)
        image.accessibilityDescription = "Ember, \(state)"
        item.button?.image = image
        item.button?.toolTip =
            "Ember: \(state)\nClick to turn red on or off, scroll to change how red.\nRight-click for options."
        redItem.state = isRed ? .on : .off
    }

    /// The moon outline, filled from the bottom up to `fraction` (0...1),
    /// like a glass filling: empty while red is off, full at 100%.
    private static func moon(filled fraction: Double) -> NSImage {
        let outline = NSImage(systemSymbolName: "moon", accessibilityDescription: nil) ?? NSImage()
        let solid = NSImage(systemSymbolName: "moon.fill", accessibilityDescription: nil) ?? outline
        let level = min(max(fraction, 0), 1)
        let image = NSImage(size: outline.size, flipped: false) { rect in
            outline.draw(in: rect)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: rect.width, height: rect.height * level)).addClip()
            solid.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if wantsMenu {
            showMenu()
        } else {
            controller.toggle()
        }
    }

    private func showMenu() {
        redItem.state = controller.isRed ? .on : .off
        slider.value = controller.redness

        let schedule = controller.config.schedule
        scheduleItem.state = controller.followsSchedule ? .on : .off
        summaryItem.title = "Red \(Self.format(schedule.red.start)) – \(Self.format(schedule.red.end))"
        let next = controller.nextScheduledChange().map(Self.describe)
        nextItem.title = next ?? ""
        nextItem.isHidden = next == nil

        switch LoginItem.status {
        case .enabled:
            loginItem.title = "Open at Login"
            loginItem.state = .on
        case .requiresApproval:
            loginItem.title = "Open at Login (allow in System Settings…)"
            loginItem.state = .mixed
        default:
            loginItem.title = "Open at Login"
            loginItem.state = .off
        }
        loginItem.isEnabled = LoginItem.isInstalled
        loginItem.toolTip = LoginItem.isInstalled ? nil : "Only available when Ember is in /Applications."

        // Attaching the menu only for this click keeps left click free for
        // toggling. performClick blocks until the menu closes.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    /// Applies a scroll if `isOverIcon`, given the icon's window and its
    /// rect in that window, says it was over the icon. Returns whether it was.
    private func scrolled(_ change: Double, if isOverIcon: (NSWindow, NSRect) -> Bool) -> Bool {
        guard let button = item.button, let window = button.window,
            isOverIcon(window, button.convert(button.bounds, to: nil))
        else { return false }
        controller.nudgeRedness(by: change)
        return true
    }

    /// Momentum after the fingers lift would keep changing the redness, so
    /// it counts for nothing; the change stops when the person stops.
    nonisolated private static func rednessChange(for event: NSEvent) -> Double {
        guard event.momentumPhase.isEmpty else { return 0 }
        return RednessScroll.change(
            deltaY: event.scrollingDeltaY,
            precise: event.hasPreciseScrollingDeltas,
            inverted: event.isDirectionInvertedFromDevice)
    }

    @objc private func toggleRed() { controller.toggle() }

    @objc private func toggleSchedule() { controller.setFollowsSchedule(!controller.followsSchedule) }

    @objc private func toggleLogin() {
        switch LoginItem.status {
        case .enabled: LoginItem.setEnabled(false)
        case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
        default: LoginItem.setEnabled(true)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Menu wording

    /// "Next: off at 9:00 PM for Standup", "Next: red on tomorrow at 8:00 PM".
    private static func describe(_ change: Schedule.Change) -> String {
        let calendar = Calendar.current
        let time = change.date.formatted(date: .omitted, time: .shortened)
        let when: String
        if calendar.isDateInToday(change.date) {
            when = "at \(time)"
        } else if calendar.isDateInTomorrow(change.date) {
            when = "tomorrow at \(time)"
        } else {
            when = "\(change.date.formatted(.dateTime.weekday(.wide))) at \(time)"
        }
        if change.state.isRed { return "Next: red on \(when)" }
        if let exclusion = change.state.exclusion { return "Next: off \(when) for \(exclusion)" }
        return "Next: off \(when)"
    }

    /// A clock time in the user's 12- or 24-hour style.
    private static func format(_ time: ClockTime) -> String {
        let calendar = Calendar.current
        var parts = calendar.dateComponents([.year, .month, .day], from: Date())
        parts.hour = time.hour
        parts.minute = time.minute
        guard let date = calendar.date(from: parts) else { return time.description }
        return date.formatted(date: .omitted, time: .shortened)
    }
}
