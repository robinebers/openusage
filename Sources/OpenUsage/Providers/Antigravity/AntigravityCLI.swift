import Darwin
import Foundation
import Synchronization

struct AntigravityCLI: Sendable {
    var root = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "com.robinebers.openusage.dev")
        .appending(path: "Antigravity")
    var executable: URL? = [
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/agy"),
        URL(filePath: "/opt/homebrew/bin/agy"),
        URL(filePath: "/usr/local/bin/agy")
    ].first { FileManager.default.isExecutableFile(atPath: $0.path) }
    var loginTimeout: Duration = .seconds(600)

    private static let install = ProviderError.unavailable("Install Antigravity CLI (agy) 1.5.22 or later, then try again.")
    private static let failed = ProviderError.unavailable("Antigravity CLI couldn’t complete the request. Try again.")
    private static let offline = ProviderError.unreachable(
        "Connection failed. Check your internet connection and try again.", offline: true
    )
    private static let timedOut = ProviderError.unavailable("Antigravity CLI timed out. Try again.")
    private static let running = Mutex<[URL: [Process]]>([:])

    func create(profile: UUID) throws {
        do {
            try checkRoot(create: true)
            try FileManager.default.createDirectory(
                at: home(profile), withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
            )
        } catch {
            AppLog.error(LogTag.auth("antigravity"), "could not create the private sign-in folder")
            throw ProviderError.unavailable("OpenUsage couldn’t create a private Antigravity sign-in folder.")
        }
    }

    func remove(profile: UUID) throws {
        try Self.running.withLock { running in
            let directory = home(profile)
            for process in running.removeValue(forKey: directory) ?? [] { Self.stop(process) }
            do {
                try checkRoot()
                try FileManager.default.removeItem(at: directory)
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
                return
            } catch {
                AppLog.error(LogTag.auth("antigravity"), "could not remove the private sign-in folder")
                throw ProviderError.unavailable("OpenUsage couldn’t remove the private Antigravity sign-in folder.")
            }
        }
    }

    func usage(profile: UUID) async throws -> Data {
        try await run(["usage", "--json"], profile: profile, timeout: .seconds(30))
    }

    func signIn(
        profile: UUID, prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>
    ) async throws -> Data {
        let data = try await run(["--version"], profile: profile, timeout: .seconds(5))
        let parts = String(decoding: data, as: UTF8.self).trimmed
            .split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]),
              (major, minor, patch) >= (1, 5, 22) else { throw Self.install }
        return try await run(
            ["acp", "--login", "--disable-telemetry"], profile: profile, timeout: loginTimeout,
            pastedCode: pastedCode, prompt: prompt
        )
    }

    private func run(
        _ arguments: [String], profile: UUID, timeout: Duration,
        pastedCode: AsyncStream<String>? = nil, prompt: @Sendable (LoginPrompt) async -> Void = { _ in }
    ) async throws -> Data {
        try Task.checkCancellation()
        guard let executable else { throw Self.install }
        let directory = home(profile)
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        // Both agy commands use HOME/.gemini/antigravity-cli. File storage keeps them out of the shared Keychain.
        process.environment = [
            "HOME": directory.path, "PATH": "/usr/bin:/bin",
            "AGY_CLI_FORCE_FILE_TOKEN_STORAGE": "1", "AGY_CLI_DISABLE_AUTO_UPDATE": "true"
        ]
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = pastedCode == nil ? FileHandle.nullDevice : input
        process.standardOutput = output
        process.standardError = errors
        for handle in [output.fileHandleForReading, errors.fileHandleForReading, input.fileHandleForWriting] {
            guard fcntl(handle.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else { throw Self.failed }
        }
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw Self.failed }

        try Self.running.withLock { running in
            do { try checkHome(directory) } catch {
                throw ProviderError.signInExpired(.antigravity)
            }
            do { try process.run() } catch { throw Self.install }
            running[directory, default: []].append(process)
        }
        defer {
            Self.running.withLock { running in
                Self.stop(process)
                running[directory]?.removeAll { $0 === process }
                if running[directory]?.isEmpty == true { running[directory] = nil }
            }
        }

        let deadline = ContinuousClock.now + timeout
        var stdout = Data(), stderr = Data()
        var sentCode = false
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw Self.timedOut }
            let exited = !process.isRunning
            try Self.drain(output.fileHandleForReading, into: &stdout)
            try Self.drain(errors.fileHandleForReading, into: &stderr)
            if exited { break }
            if let pastedCode, !sentCode, let url = try AntigravityLogin.authorizationURL(in: stdout) {
                await prompt(.browser(url, acceptsPastedCode: true))
                let code = try await Self.waitForCode(pastedCode, process: process, deadline: deadline)
                do {
                    try input.fileHandleForWriting.write(contentsOf: Data((code + "\n").utf8))
                    try input.fileHandleForWriting.close()
                } catch { throw Self.failed }
                sentCode = true
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard process.terminationStatus == 0 else {
            let message = String(decoding: stderr, as: UTF8.self)
            if message.contains(#"unexpected argument "usage""#) { throw Self.install }
            if message.contains("Please sign in to view account usage") {
                throw ProviderError.signInExpired(.antigravity)
            }
            if pastedCode != nil { throw LoginError.failed("Antigravity couldn’t sign you in. Try signing in again.") }
            if Self.isOfflineFailure(message) { throw Self.offline }
            throw Self.failed
        }
        guard pastedCode == nil || sentCode else { throw LoginError.invalidResponse }
        return stdout
    }

    /// Go's network errors when the CLI has no route or DNS, so the refresh can retry the way an
    /// offline URLSession read does instead of waiting out the slower refusal backoff.
    private static func isOfflineFailure(_ message: String) -> Bool {
        let text = message.lowercased()
        return ["network is unreachable", "no route to host", "network is down", "no such host",
                "temporary failure in name resolution"].contains { text.contains($0) }
    }

    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        guard kill(pid, SIGKILL) == 0 else { return }
        // Process.waitUntilExit can stall a worker's run loop. Leave reaping to Foundation.
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
    }

    private static func drain(_ handle: FileHandle, into data: inout Data) throws {
        var bytes = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = read(handle.fileDescriptor, &bytes, bytes.count)
            if count == 0 || (count < 0 && errno == EAGAIN) { return }
            if count < 0 && errno == EINTR { continue }
            guard count > 0, data.count + count <= 4_194_304 else { throw failed }
            data.append(contentsOf: bytes.prefix(count))
        }
    }

    private static func waitForCode(
        _ input: AsyncStream<String>, process: Process, deadline: ContinuousClock.Instant
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { tasks in
            defer { tasks.cancelAll() }
            tasks.addTask {
                var iterator = input.makeAsyncIterator()
                guard let value = await iterator.next() else {
                    try Task.checkCancellation()
                    throw LoginError.cancelled
                }
                let code = value.trimmed
                guard !code.isEmpty, code.utf8.count <= 8192, !code.contains(where: \.isNewline) else {
                    throw LoginError.invalidCode
                }
                return code
            }
            tasks.addTask {
                while process.isRunning {
                    guard ContinuousClock.now < deadline else { throw timedOut }
                    try await Task.sleep(for: .milliseconds(200))
                }
                throw failed
            }
            guard let code = try await tasks.next() else { throw LoginError.cancelled }
            return code
        }
    }
}
