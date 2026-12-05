import Foundation
import Testing
@testable import RamalCore

@Suite struct SubprocessTests {
    @Test func stopsACommandThatOutlivesItsTimeout() async throws {
        let start = Date()
        await #expect(throws: GitError.self) {
            try await Subprocess.run("/bin/sleep", ["30"], in: nil, timeout: 1)
        }
        #expect(Date().timeIntervalSince(start) < 6)
    }

    @Test func cancellingTheTaskStopsTheCommand() async throws {
        let start = Date()
        let task = Task { try await Subprocess.run("/bin/sleep", ["30"], in: nil) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(start) < 6)
    }

    @Test func cancelledBeforeStartingNeverRuns() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("ramal-never-" + UUID().uuidString)
        let task = Task {
            try await Task.sleep(for: .seconds(5))
            return try await Subprocess.run("/usr/bin/touch", [marker.path], in: nil)
        }
        task.cancel()
        _ = try? await task.value
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func aBackgroundChildKeepingThePipeOpenDoesNotBlock() async throws {
        let start = Date()
        let output = try await Subprocess.run("/bin/sh", ["-c", "sleep 8 & echo hi"], in: nil)
        #expect(output == "hi\n")
        #expect(Date().timeIntervalSince(start) < 1.8)
    }

    @Test func largeOutputOnBothStreamsIsReadWhole() async throws {
        let script = "head -c 3000000 /dev/zero | tr '\\0' a; head -c 3000000 /dev/zero | tr '\\0' b >&2"
        let output = try await Subprocess.run("/bin/sh", ["-c", script], in: nil)
        #expect(output.utf8.count == 3_000_000)
    }

    @Test func failureCarriesStandardError() async throws {
        do {
            try await Subprocess.run("/bin/sh", ["-c", "echo oops >&2; exit 3"], in: nil)
            Issue.record("expected a failure")
        } catch let error as GitError {
            #expect(error.message == "oops")
            #expect(error.status == 3)
        }
    }
}

@Suite struct NetworkEnvironmentTests {
    @Test func addsStallLimitsAndABatchSSHWhenTheUserHasNone() {
        let environment = Git.networkEnvironment(inherited: [:], sshCommandConfigured: false)
        #expect(environment["GIT_HTTP_LOW_SPEED_LIMIT"] == "1000")
        #expect(environment["GIT_HTTP_LOW_SPEED_TIME"] == "60")
        let ssh = try! #require(environment["GIT_SSH_COMMAND"])
        #expect(ssh.hasPrefix("ssh "))
        #expect(ssh.contains("BatchMode=yes"))
        #expect(ssh.contains("ConnectTimeout="))
        #expect(ssh.contains("ServerAliveInterval="))
    }

    @Test func leavesTheUsersOwnSSHAndLimitsAlone() {
        #expect(Git.networkEnvironment(inherited: [:], sshCommandConfigured: true)["GIT_SSH_COMMAND"] == nil)
        #expect(Git.networkEnvironment(inherited: ["GIT_SSH_COMMAND": "x"], sshCommandConfigured: false)["GIT_SSH_COMMAND"] == nil)
        #expect(Git.networkEnvironment(inherited: ["GIT_SSH": "x"], sshCommandConfigured: false)["GIT_SSH_COMMAND"] == nil)
        let limits = Git.networkEnvironment(
            inherited: ["GIT_HTTP_LOW_SPEED_LIMIT": "5", "GIT_HTTP_LOW_SPEED_TIME": "9"], sshCommandConfigured: false)
        #expect(limits["GIT_HTTP_LOW_SPEED_LIMIT"] == nil)
        #expect(limits["GIT_HTTP_LOW_SPEED_TIME"] == nil)
    }
}
