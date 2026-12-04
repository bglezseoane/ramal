import Foundation

/// Command templates such as `mytool --profile {PROFILE}`.
public enum Template {
    /// A command line plus the environment variables its placeholders read.
    public struct Rendered: Equatable, Sendable {
        public let command: String
        public let environment: [String: String]

        public init(command: String, environment: [String: String]) {
            self.command = command
            self.environment = environment
        }
    }

    /// Replaces each `{KEY}` with a quoted reference to an environment
    /// variable holding its value, so a value is never parsed by the shell,
    /// even when the placeholder sits inside quotes. Unknown keys are left
    /// untouched.
    public static func render(_ template: String, values: [String: String]) -> Rendered {
        var result = ""
        var environment: [String: String] = [:]
        var variables: [String: String] = [:]   // key → variable name
        var rest = template[...]
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            let after = rest[rest.index(after: open)...]
            if let close = after.firstIndex(of: "}"), let value = values[String(after[..<close])] {
                let key = String(after[..<close])
                let variable = variables[key] ?? "RAMAL_VALUE_\(variables.count)"
                variables[key] = variable
                environment[variable] = value
                result += "\"${\(variable)}\""
                rest = after[after.index(after: close)...]
            } else {
                result.append("{")
                rest = after
            }
        }
        return Rendered(command: result + rest, environment: environment)
    }
}
