import EmberCore
import Foundation
import os

/// Runs config.json's `run` commands when red turns on or off, when the
/// redness changes while red is on, and again after the Mac wakes.
///
/// One command at a time. If the state changes while a command runs, only
/// the newest state's command runs after it, so a slow command can't finish
/// last and leave an older state behind. A command gets 30 seconds before
/// Ember stops it. Each command's environment says the state; see
/// `StateCommands.environment`.
@MainActor
final class StateCommandRunner {
    private static let timeLimit: TimeInterval = 30
    /// A slider drag reports many values; run once it rests this long.
    private static let rednessSettle: TimeInterval = 0.4

    /// What a command is asked to match. The redness only counts while red
    /// is on, so moving the slider never re-runs the `normal` command.
    private struct Request: Equatable {
        var red: Bool
        var redness: Double

        static func == (a: Request, b: Request) -> Bool {
            a.red == b.red && (!a.red || a.redness == b.redness)
        }
    }

    private let commands: StateCommands
    private let log = Logger(subsystem: "dev.unlux.ember", category: "run")
    private var running: Process?
    /// The request whose command last started, or was skipped for having none.
    private var handled: Request?
    /// What the displays show now.
    private var wanted: Request?
    private var wantedAt = Date()
    private var pendingRedness: DispatchWorkItem?

    init(commands: StateCommands) {
        self.commands = commands
    }

    /// Red is now on or off, at this redness. Runs that state's command
    /// unless it already ran for it. A redness change alone waits until the
    /// slider rests.
    func report(red: Bool, redness: Double) {
        let request = Request(red: red, redness: redness)
        let onlyRednessMoved = red && wanted?.red == true && request != wanted
        pendingRedness?.cancel()
        pendingRedness = nil
        if onlyRednessMoved {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.want(request) }
            }
            pendingRedness = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.rednessSettle, execute: work)
        } else {
            want(request)
        }
    }

    /// Runs the current state's command again, as after a wake, when a
    /// device the command controls may have lost its setting.
    func rerun() {
        handled = nil
        wantedAt = Date()
        runNextIfIdle()
    }

    /// For quitting: stop any command still running and start this state's
    /// right away. The command keeps running after Ember exits.
    func reportFinal(red: Bool, redness: Double) {
        pendingRedness?.cancel()
        pendingRedness = nil
        running?.terminate()
        running = nil
        want(Request(red: red, redness: redness))
    }

    private func want(_ request: Request) {
        if request != wanted { wantedAt = Date() }
        wanted = request
        runNextIfIdle()
    }

    private func runNextIfIdle() {
        guard running == nil, let wanted, wanted != handled else { return }
        handled = wanted
        guard let command = commands.command(whenRed: wanted.red) else { return }

        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ProcessInfo.processInfo.environment.merging(
            StateCommands.environment(red: wanted.red, redness: wanted.redness, at: wantedAt)
        ) { _, ours in ours }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finished(finished, status: status, command: command) }
            }
        }
        do {
            try process.run()
        } catch {
            log.error("can't run \(command, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return
        }
        running = process
        log.notice(
            "red \(wanted.red ? "on" : "off", privacy: .public) at redness \(wanted.redness, format: .fixed(precision: 2), privacy: .public): running \(command, privacy: .public)"
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeLimit) { [weak self, weak process] in
            MainActor.assumeIsolated {
                guard let self, let process, self.running === process else { return }
                self.log.error("stopping \(command, privacy: .public) after \(Self.timeLimit) s")
                process.terminate()
            }
        }
    }

    private func finished(_ process: Process, status: Int32, command: String) {
        if status != 0 {
            log.error("\(command, privacy: .public) exited with status \(status)")
        }
        guard running === process else { return }
        running = nil
        runNextIfIdle()
    }
}
