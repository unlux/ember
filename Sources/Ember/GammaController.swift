import CoreGraphics
import EmberCore
import os

/// Owns every colour-table change Ember makes.
///
/// Rule: a display's baseline (its normal table) is only ever read straight
/// after `CGDisplayRestoreColorSyncSettings()`. That way a tinted table can
/// never be mistaken for the normal one and baked in.
///
/// Brightness apps such as Vorssaint dim a monitor they can't reach over DDC
/// by writing its table scaled down. Ember reads that scale as the display's
/// dim level and keeps red at it, instead of undoing the dimming.
@MainActor
final class GammaController {
    private let log = Logger(subsystem: "dev.unlux.ember", category: "gamma")

    /// What is on screen now; nil when the displays are untouched.
    private(set) var currentTint: Tint?
    /// Normal tables, keyed by display UUID. Empty while untouched.
    private var baselines: [String: GammaTable] = [:]
    /// Displays with no readable table. Remembered so `enforce()` doesn't
    /// restart from scratch, and flash every display, on each watchdog tick.
    private var unsupported: Set<String> = []
    /// Brightness another app has set by scaling a display's table, keyed by
    /// display UUID. Missing means full brightness.
    private var dimLevels: [String: Float] = [:]

    /// Puts `tint` on every display. Called once per frame during a fade.
    func show(_ tint: Tint) {
        if currentTint == nil {
            captureBaselines(tint: nil)
        }
        currentTint = tint
        for display in Display.active() {
            guard let baseline = baselines[display.uuid] else { continue }
            write(expectedTable(for: display, baseline: baseline, tint: tint), to: display)
        }
    }

    /// Hands every display back to its ColorSync profile, kept at any dim
    /// level another app has set.
    func restore() {
        var levels: [String: Float] = [:]
        for display in Display.active() {
            levels[display.uuid] = shownDimLevel(of: display) ?? dimLevels[display.uuid]
        }
        CGDisplayRestoreColorSyncSettings()
        for display in Display.active() {
            guard let level = levels[display.uuid], let normal = display.readTable() else { continue }
            write(normal.scaled(by: level), to: display)
        }
        currentTint = nil
        baselines.removeAll()
        unsupported.removeAll()
        dimLevels.removeAll()
    }

    /// Re-reads all baselines and re-applies the current tint. Used when
    /// displays are added, removed or reconfigured.
    func reapplyFromScratch() {
        guard let tint = currentTint else { return }
        captureBaselines(tint: tint)
        show(tint)
        log.info("re-applied to \(self.baselines.count, privacy: .public) display(s) after a display change")
    }

    /// Re-applies the tint to any display whose table no longer matches,
    /// such as after sleep. If another app dimmed the display, keeps red at
    /// that level. Reads only, so it can run twice a second.
    func enforce() {
        guard let tint = currentTint else { return }
        let displays = Display.active()
        if displays.contains(where: { baselines[$0.uuid] == nil && !unsupported.contains($0.uuid) }) {
            reapplyFromScratch()
            return
        }
        for display in displays {
            guard let baseline = baselines[display.uuid] else { continue }
            let current = display.readTable()
            if let current, current.matches(expectedTable(for: display, baseline: baseline, tint: tint)) { continue }
            let level = current.flatMap { baseline.dimLevel(of: $0, tint: tint) }
            setDimLevel(level, for: display)
            if let level, level < 1 {
                log.notice(
                    "display \(display.id, privacy: .public) dimmed to \(Double(level), format: .fixed(precision: 3), privacy: .public) by another app; keeping red at that level"
                )
            } else {
                log.notice("display \(display.id, privacy: .public) lost its tint; re-applying")
            }
            write(expectedTable(for: display, baseline: baseline, tint: tint), to: display)
        }
    }

    /// `tint` is what Ember has on screen now, or nil when red is off; it
    /// tells the dim check what the current tables should look like.
    private func captureBaselines(tint: Tint?) {
        var shown: [String: GammaTable] = [:]
        for display in Display.active() {
            shown[display.uuid] = display.readTable()
        }
        CGDisplayRestoreColorSyncSettings()
        baselines.removeAll()
        unsupported.removeAll()
        dimLevels.removeAll()
        for display in Display.active() {
            if let table = display.readTable() {
                baselines[display.uuid] = table
                setDimLevel(shown[display.uuid].flatMap { table.dimLevel(of: $0, tint: tint) }, for: display)
            } else {
                unsupported.insert(display.uuid)
                log.error("display \(display.id, privacy: .public) has no readable colour table; leaving it alone")
            }
        }
    }

    /// The dim level the display shows now, judged against its baseline and
    /// the current tint. Nil when untouched or unrecognised.
    private func shownDimLevel(of display: Display) -> Float? {
        guard let baseline = baselines[display.uuid], let current = display.readTable() else { return nil }
        return baseline.dimLevel(of: current, tint: currentTint).flatMap { $0 < 1 ? $0 : nil }
    }

    private func setDimLevel(_ level: Float?, for display: Display) {
        if let level, level < 1 {
            dimLevels[display.uuid] = level
        } else {
            dimLevels[display.uuid] = nil
        }
    }

    private func expectedTable(for display: Display, baseline: GammaTable, tint: Tint) -> GammaTable {
        let table = baseline.tinted(by: tint)
        guard let level = dimLevels[display.uuid] else { return table }
        return table.scaled(by: level)
    }

    private func write(_ table: GammaTable, to display: Display) {
        let result = display.write(table)
        if result != .success {
            log.error(
                "CGSetDisplayTransferByTable failed (\(result.rawValue, privacy: .public)) on display \(display.id, privacy: .public)"
            )
        }
    }
}
