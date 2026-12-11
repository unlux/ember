import Foundation

/// A person's settings, read from `~/.config/ember/config.json`. Every key is
/// optional; a missing file means `Config.standard`. See config.example.json.
///
///     {
///       "red": { "from": "20:00", "to": "07:00" },
///       "exclusions": [
///         { "name": "Standup", "days": ["mon", "tue", "wed", "thu", "fri"],
///           "from": "21:00", "to": "22:00" }
///       ],
///       "fadeSeconds": 0.6,
///       "run": { "red": "~/bin/night-theme", "normal": "~/bin/day-theme" }
///     }
public struct Config: Equatable, Sendable {
    /// When the schedule turns red on, and the times it keeps red off.
    public var schedule: Schedule
    /// How long red takes to fade in or out. 0 switches instantly.
    public var fadeSeconds: Double
    /// Shell commands to run when red turns on or off.
    public var commands: StateCommands

    public init(schedule: Schedule, fadeSeconds: Double, commands: StateCommands = .none) {
        self.schedule = schedule
        self.fadeSeconds = fadeSeconds
        self.commands = commands
    }

    /// Red from 8 PM to 7 AM, no exclusions, 0.6 s fades.
    public static let standard = Config(
        schedule: Schedule(red: TimeWindow(from: ClockTime(20), to: ClockTime(7))),
        fadeSeconds: 0.6
    )

    /// Strict on purpose: unknown keys and malformed values are errors that
    /// name the exact spot, so a typo can't be silently ignored.
    public static func parse(_ data: Data) throws -> Config {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ConfigError("not valid JSON (\(error.localizedDescription))")
        }
        guard let root = json as? [String: Any] else { throw ConfigError("the top level must be an object { … }") }
        try requireOnly(["red", "exclusions", "fadeSeconds", "run"], in: root, at: "")

        var red = standard.schedule.red
        if let value = root["red"] {
            red = try window(value, at: "red")
        }

        var exclusions: [Exclusion] = []
        if let value = root["exclusions"] {
            guard let list = value as? [Any] else { throw ConfigError("exclusions: must be a list [ … ]") }
            exclusions = try list.enumerated().map { try exclusion($1, at: "exclusions[\($0)]") }
        }

        var fadeSeconds = standard.fadeSeconds
        if let value = root["fadeSeconds"] {
            // `is Bool` would also match the numbers 0 and 1, so ask
            // CoreFoundation whether it's a real JSON true/false.
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                (0...10).contains(number.doubleValue)
            else { throw ConfigError("fadeSeconds: must be a number from 0 to 10") }
            fadeSeconds = number.doubleValue
        }

        var commands = StateCommands.none
        if let value = root["run"] {
            guard let object = value as? [String: Any] else {
                throw ConfigError("run: must be an object like { \"red\": \"…\", \"normal\": \"…\" }")
            }
            try requireOnly(["red", "normal"], in: object, at: "run")
            commands = StateCommands(
                red: try command(object["red"], at: "run.red"),
                normal: try command(object["normal"], at: "run.normal")
            )
        }

        return Config(
            schedule: Schedule(red: red, exclusions: exclusions), fadeSeconds: fadeSeconds, commands: commands)
    }

    // MARK: - Pieces

    private static func window(_ value: Any, at path: String) throws -> TimeWindow {
        guard let object = value as? [String: Any] else {
            throw ConfigError("\(path): must be an object like { \"from\": \"20:00\", \"to\": \"07:00\" }")
        }
        try requireOnly(["from", "to"], in: object, at: path)
        return TimeWindow(
            from: try time(object["from"], at: "\(path).from"),
            to: try time(object["to"], at: "\(path).to")
        )
    }

    private static func exclusion(_ value: Any, at path: String) throws -> Exclusion {
        guard let object = value as? [String: Any] else { throw ConfigError("\(path): must be an object { … }") }
        try requireOnly(["name", "days", "from", "to"], in: object, at: path)
        guard let name = object["name"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ConfigError("\(path).name: needs a name, such as \"Standup\"")
        }
        guard let dayNames = object["days"] as? [String], !dayNames.isEmpty else {
            throw ConfigError("\(path).days: needs a list of days, such as [\"mon\", \"wed\"]")
        }
        let days = try dayNames.map { name in
            guard let day = Weekday(shortName: name) else {
                throw ConfigError("\(path).days: \"\(name)\" is not one of mon, tue, wed, thu, fri, sat, sun")
            }
            return day
        }
        return Exclusion(
            name,
            on: Set(days),
            from: try time(object["from"], at: "\(path).from"),
            to: try time(object["to"], at: "\(path).to")
        )
    }

    private static func time(_ value: Any?, at path: String) throws -> ClockTime {
        guard let text = value as? String else {
            throw ConfigError("\(path): missing; use 24-hour time like \"21:30\"")
        }
        guard let time = ClockTime(parsing: text) else {
            throw ConfigError("\(path): \"\(text)\" is not a 24-hour time like \"21:30\"")
        }
        return time
    }

    private static func command(_ value: Any?, at path: String) throws -> String? {
        guard let value else { return nil }
        guard let text = value as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ConfigError("\(path): must be a shell command in a string, such as \"~/bin/night-theme\"")
        }
        return text
    }

    private static func requireOnly(_ allowed: Set<String>, in object: [String: Any], at path: String) throws {
        if let unknown = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            let place = path.isEmpty ? "" : "\(path): "
            throw ConfigError(
                "\(place)unknown key \"\(unknown)\"; allowed: \(allowed.sorted().joined(separator: ", "))")
        }
    }
}

/// Shell commands from config.json's `run`, such as switching an app to a
/// theme that reads well in red. Ember runs each with `/bin/sh -c`.
public struct StateCommands: Equatable, Sendable {
    /// Run when red turns on.
    public var red: String?
    /// Run when red turns off, including when Ember quits.
    public var normal: String?

    public init(red: String? = nil, normal: String? = nil) {
        self.red = red
        self.normal = normal
    }

    public static let none = StateCommands()

    /// The command for a state, or nil when there is none.
    public func command(whenRed isRed: Bool) -> String? {
        isRed ? red : normal
    }

    /// Variables Ember adds to each command's environment, so a command can
    /// match the screen (for example, a mouse light in the same colour):
    ///
    /// - `EMBER_STATE`: `red` or `normal`
    /// - `EMBER_REDNESS`: the slider, `0.000` to `1.000`
    /// - `EMBER_TINT`: red, green and blue multipliers on screen, such as
    ///   `1.000 0.585 0.250`; `1.000 1.000 1.000` when red is off
    /// - `EMBER_TIME_MS`: when Ember asked for this state, in milliseconds
    ///   since 1970. A command that hands work to another process can use it
    ///   to drop a request older than one it already applied.
    public static func environment(red isRed: Bool, redness: Double, at date: Date) -> [String: String] {
        let tint = isRed ? Tint.redness(redness) : .neutral
        let clamped = redness.isNaN ? 0 : min(max(redness, 0), 1)
        return [
            "EMBER_STATE": isRed ? "red" : "normal",
            "EMBER_REDNESS": String(format: "%.3f", clamped),
            "EMBER_TINT": String(format: "%.3f %.3f %.3f", tint.red, tint.green, tint.blue),
            "EMBER_TIME_MS": String(Int64((date.timeIntervalSince1970 * 1000).rounded())),
        ]
    }
}

/// What's wrong with config.json, phrased for the person or agent fixing it.
public struct ConfigError: Error, Equatable, CustomStringConvertible {
    public let description: String
    init(_ description: String) { self.description = description }
}

extension Config {
    /// One line per rule, for `Ember --check-config`.
    public var summary: String {
        func days(_ set: Set<Weekday>) -> String {
            Weekday.allCases.filter(set.contains).map(\.shortName).joined(separator: ",")
        }
        func span(_ window: TimeWindow) -> String { "\(window.start)–\(window.end)" }
        var lines = ["red \(span(schedule.red)) every day"]
        for exclusion in schedule.exclusions {
            lines.append("off \(span(exclusion.window)) on \(days(exclusion.days)) for \(exclusion.name)")
        }
        lines.append("fade \(fadeSeconds) s")
        if let red = commands.red { lines.append("when red turns on, run: \(red)") }
        if let normal = commands.normal { lines.append("when red turns off, run: \(normal)") }
        return lines.joined(separator: "\n")
    }
}

extension ClockTime: CustomStringConvertible {
    /// "07:00", "21:30".
    public var description: String {
        String(format: "%02d:%02d", hour, minute)
    }
}
