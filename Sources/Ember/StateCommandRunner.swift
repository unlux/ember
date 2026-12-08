import EmberCore
import Foundation
import os

/// Runs config.json's `run` commands when red turns on or off.
///
/// One command at a time. If red flips while a command runs, only the newest
/// state's command runs after it, so a slow command can't finish last and
/// leave the other state behind. A command gets 30 seconds before Ember stops
/// it.
@MainActor
final class StateCommandRunner {
    private static let timeLimit: TimeInterval = 30

    private let commands: StateCommands
    private let log = Logger(subsystem: "dev.unlux.ember", category: "run")
    private var running: Process?
    /// The state whose command last started, or was skipped for having none.
    private var handled: Bool?
    /// The state the displays are in now.
    private var wanted: Bool?

    init(commands: StateCommands) {
        self.commands = commands
    }

    /// Red is now on or off. Runs that state's command unless it already ran.
    func report(red: Bool) {
        wanted = red
        runNextIfIdle()
    }

    /// For quitting: stop any command still running and start this state's
    /// right away. The command keeps running after Ember exits.
    func reportFinal(red: Bool) {
        running?.terminate()
        running = nil
        report(red: red)
    }

    private func runNextIfIdle() {
        guard running == nil, let wanted, wanted != handled else { return }
        handled = wanted
        guard let command = commands.command(whenRed: wanted) else { return }

        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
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
        log.notice("red \(wanted ? "on" : "off", privacy: .public): running \(command, privacy: .public)")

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
