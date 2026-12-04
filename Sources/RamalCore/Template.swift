import Foundation

/// Command templates such as `mytool --profile {PROFILE}`.
public enum Template {
    /// Replaces each `{KEY}` with its value, quoted for the shell. Unknown
    /// keys are left untouched.
    public static func render(_ template: String, values: [String: String]) -> String {
        var result = ""
        var rest = template[...]
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            let after = rest[rest.index(after: open)...]
            if let close = after.firstIndex(of: "}"), let value = values[String(after[..<close])] {
                result += quote(value)
                rest = after[after.index(after: close)...]
            } else {
                result.append("{")
                rest = after
            }
        }
        return result + rest
    }

    /// Single-quotes a value so the shell reads it as one literal word.
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
