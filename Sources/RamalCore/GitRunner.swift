import Foundation

/// A command that exited with a non-zero status. `message` is what the
/// command itself printed, unchanged.
public struct GitError: Error, LocalizedError, Sendable {
    public let command: String
    public let message: String
    public let status: Int32

    public var errorDescription: String? { message.isEmpty ? "\(command) failed (\(status))" : message }
}

public enum Subprocess {
    /// Install folders put in front of a `PATH` that lacks them: an app
    /// launched from Finder gets a minimal one, and the user's own `git`,
    /// hooks and helpers usually live in these rather than in `/usr/bin`.
    static let extraPath = ["/usr/local/bin", "/opt/homebrew/bin"]

    /// Variables that point git at a specific repository. Inherited from a
    /// hook or a shell, they would make every command act on that one.
    static let repositoryVariables = [
        "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_PREFIX",
        "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_NAMESPACE",
    ]

    static func environment(base: [String: String], extra: [String: String]) -> [String: String] {
        var environment = base
        for name in repositoryVariables { environment[name] = nil }
        let path = (environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map(String.init)
        environment["PATH"] = (extraPath.filter { !path.contains($0) } + path).joined(separator: ":")
        environment.merge(extra) { _, new in new }
        return environment
    }

    /// Runs a process to completion and returns its standard output.
    public static func run(
        _ executable: String, _ arguments: [String], in directory: URL?, environment extra: [String: String] = [:]
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try runSync(executable, arguments, in: directory, environment: extra) })
            }
        }
    }

    static func runSync(
        _ executable: String, _ arguments: [String], in directory: URL?, environment extra: [String: String]
    ) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory

        process.environment = environment(base: ProcessInfo.processInfo.environment, extra: extra)

        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try process.run()

        // Drain both pipes at once so a chatty stderr cannot block the child.
        var errorData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errorData = errors.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()

        let stdout = String(decoding: outputData, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            let stderr = String(decoding: errorData, as: UTF8.self)
            let message = [stdout, stderr]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            let command = commandName(executable, arguments)
            throw GitError(command: command, message: message, status: process.terminationStatus)
        }
        return stdout
    }

    /// A short name for errors: `git switch nope`, skipping `env` and `-c` options.
    static func commandName(_ executable: String, _ arguments: [String]) -> String {
        let program = URL(fileURLWithPath: executable).lastPathComponent
        var words = program == "env" ? arguments[...] : ([program] + arguments)[...]
        guard let first = words.popFirst() else { return program }
        // Only the `-c key=value` pairs before the subcommand are git's own.
        while words.first == "-c" { words = words.dropFirst(2) }
        return ([first] + words.prefix(2)).joined(separator: " ")
    }
}

public enum Git {
    /// Options that make output stable and keep git from ever waiting for input.
    static let baseArguments = ["git", "-c", "color.ui=never", "-c", "core.quotepath=false"]
    static let environment = [
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_EDITOR": "true",
        "GIT_OPTIONAL_LOCKS": "0",
    ]

    /// Runs the user's `git` in `directory` and returns its standard output.
    @discardableResult
    public static func run(_ arguments: [String], in directory: URL?) async throws -> String {
        try await Subprocess.run("/usr/bin/env", baseArguments + arguments, in: directory, environment: environment)
    }
}

public enum Shell {
    /// Runs a rendered command line through the user's login shell.
    @discardableResult
    public static func run(_ rendered: Template.Rendered, in directory: URL) async throws -> String {
        // Git run by the command must not wait for input either.
        try await Subprocess.run(
            "/bin/zsh", ["-lc", rendered.command], in: directory,
            environment: Git.environment.merging(rendered.environment) { _, value in value })
    }
}
