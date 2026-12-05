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

    /// How long a process gets after SIGTERM before it is killed.
    static let killGrace: TimeInterval = 3
    /// How long to wait for the pipes to close once the process has exited:
    /// a background child it left behind may hold them open indefinitely.
    static let pipeGrace: TimeInterval = 1

    /// Runs a process to completion and returns its standard output.
    ///
    /// Cancelling the calling task stops the process; so does `timeout`,
    /// which then throws a `GitError` saying so.
    public static func run(
        _ executable: String, _ arguments: [String], in directory: URL?, environment extra: [String: String] = [:],
        timeout: TimeInterval? = nil
    ) async throws -> String {
        let control = Control()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try runSync(executable, arguments, in: directory, environment: extra, timeout: timeout, control: control)
                    })
                }
            }
        } onCancel: {
            control.cancel()
        }
    }

    /// Lets a cancellation, from any thread, stop a process that may not
    /// have started yet.
    final class Control: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        var isCancelled: Bool { lock.withLock { cancelled } }

        func start(_ process: Process) throws {
            try lock.withLock {
                if cancelled { throw CancellationError() }
                try process.run()
                self.process = process
            }
        }

        func cancel() {
            let process = lock.withLock { () -> Process? in
                cancelled = true
                return self.process
            }
            if let process { Subprocess.stop(process) }
        }
    }

    /// SIGTERM now, SIGKILL if it is still running after `killGrace`.
    static func stop(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + killGrace) {
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    /// Gathers what a pipe delivers as it arrives, so the child never blocks
    /// on a full pipe and the reader never blocks on a pipe that stays open.
    final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private let closed = DispatchSemaphore(value: 0)
        private let handle: FileHandle

        init(_ handle: FileHandle) {
            self.handle = handle
            handle.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                guard let self else { return }
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    self.closed.signal()
                } else {
                    self.lock.withLock { self.data.append(chunk) }
                }
            }
        }

        func finish(by deadline: DispatchTime) -> Data {
            if closed.wait(timeout: deadline) == .timedOut { handle.readabilityHandler = nil }
            return lock.withLock { data }
        }
    }

    static func runSync(
        _ executable: String, _ arguments: [String], in directory: URL?, environment extra: [String: String],
        timeout: TimeInterval?, control: Control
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
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        let outputCollector = Collector(output.fileHandleForReading)
        let errorCollector = Collector(errors.fileHandleForReading)
        try control.start(process)

        var timedOut = false
        if let timeout, exited.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            stop(process)
            exited.wait()
        } else if timeout == nil {
            exited.wait()
        }
        let deadline = DispatchTime.now() + pipeGrace
        let outputData = outputCollector.finish(by: deadline)
        let errorData = errorCollector.finish(by: deadline)

        if control.isCancelled { throw CancellationError() }
        if timedOut, let timeout {
            throw GitError(
                command: commandName(executable, arguments),
                message: "\(commandName(executable, arguments)) was stopped: it did not finish within \(Int(timeout)) seconds.",
                status: -1)
        }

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

    /// Reads (status, branches, history) never take this long unless stuck.
    public static let readTimeout: TimeInterval = 120
    /// Local changes may run hooks, so they get longer.
    public static let localTimeout: TimeInterval = 600

    /// Runs the user's `git` in `directory` and returns its standard output.
    ///
    /// A `network` command gets no overall deadline (a large clone is slow),
    /// but stalls are cut off: see `networkEnvironment`. Cancel the calling
    /// task to stop it.
    @discardableResult
    public static func run(
        _ arguments: [String], in directory: URL?, timeout: TimeInterval? = readTimeout, network: Bool = false
    ) async throws -> String {
        var environment = environment
        if network {
            let configured = await sshCommandConfigured(in: directory)
            environment.merge(networkEnvironment(inherited: ProcessInfo.processInfo.environment, sshCommandConfigured: configured)) {
                _, new in new
            }
        }
        return try await Subprocess.run(
            "/usr/bin/env", baseArguments + arguments, in: directory, environment: environment, timeout: network ? nil : timeout)
    }

    /// Variables that make a stalled transfer fail instead of hanging: a slow
    /// HTTP transfer is cut after a minute below 1 KB/s, and ssh never waits
    /// on a prompt (a passphrase, an unknown host key) and notices a dead
    /// connection. Whatever the user set up themselves is left alone.
    static func networkEnvironment(inherited: [String: String], sshCommandConfigured: Bool) -> [String: String] {
        var environment: [String: String] = [:]
        if inherited["GIT_HTTP_LOW_SPEED_LIMIT"] == nil, inherited["GIT_HTTP_LOW_SPEED_TIME"] == nil {
            environment["GIT_HTTP_LOW_SPEED_LIMIT"] = "1000"
            environment["GIT_HTTP_LOW_SPEED_TIME"] = "60"
        }
        if !sshCommandConfigured, inherited["GIT_SSH_COMMAND"] == nil, inherited["GIT_SSH"] == nil {
            environment["GIT_SSH_COMMAND"] =
                "ssh -o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"
        }
        return environment
    }

    /// Whether `core.sshCommand` is set for `directory` (or globally).
    static func sshCommandConfigured(in directory: URL?) async -> Bool {
        let value = try? await Subprocess.run(
            "/usr/bin/env", baseArguments + ["config", "--get", "core.sshCommand"], in: directory,
            environment: environment, timeout: 10)
        return !(value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum Shell {
    /// Runs a rendered command line through the user's login shell.
    @discardableResult
    public static func run(_ rendered: Template.Rendered, in directory: URL) async throws -> String {
        // Git run by the command must not wait for input either.
        try await Subprocess.run(
            "/bin/zsh", ["-lc", rendered.command], in: directory,
            environment: Git.environment.merging(rendered.environment) { _, value in value },
            timeout: Git.localTimeout)
    }
}
