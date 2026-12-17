import Foundation
import XCTest
@testable import OpenUsage

final class AntigravityCLITests: XCTestCase {
    private static let authorization = "https://accounts.google.com/o/oauth2/auth?redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&state=example"

    private func fixture(_ body: String, version: String = "1.5.22") throws -> AntigravityCLI {
        let directory = FileManager.default.temporaryDirectory.appending(path: "Antigravity Test \(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let executable = directory.appending(path: "agy")
        let script = """
        #!/bin/sh
        set -eu
        [ "$PWD" -ef "$HOME" ]
        [ "$PATH" = /usr/bin:/bin ]
        [ "$AGY_CLI_FORCE_FILE_TOKEN_STORAGE" = 1 ]
        [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ]
        if [ "$*" = --version ]; then [ ! -e signed-in ]; echo '\(version)'; exit 0; fi
        \(body)
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return AntigravityCLI(root: directory.appending(path: "Profiles"), executable: executable, loginTimeout: .seconds(3))
    }

    private static func code(_ value: String) -> AsyncStream<String> {
        AsyncStream {
            $0.yield(value)
            $0.finish()
        }
    }

    func testFindsExecutableMiseInstallInsteadOfShim() throws {
        let fm = FileManager.default
        let systemRoot = fm.temporaryDirectory.appending(path: UUID().uuidString)
        let home = systemRoot.appending(path: "Users/test")
        let mise = home.appending(path: ".local/share/mise")
        let installs = mise.appending(path: "installs/antigravity-cli")
        let version = installs.appending(path: "1.5.25")
        try fm.createDirectory(at: version, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: systemRoot) }
        try fm.createDirectory(at: mise.appending(path: "shims"), withIntermediateDirectories: true)
        let shim = mise.appending(path: "shims/agy")
        try Data().write(to: shim)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shim.path)

        let binary = version.appending(path: "antigravity")
        try Data().write(to: binary)
        try fm.createSymbolicLink(atPath: version.appending(path: "agy").path, withDestinationPath: "antigravity")
        let latest = installs.appending(path: "latest")
        try fm.createSymbolicLink(atPath: latest.path, withDestinationPath: "./1.5.25")
        XCTAssertNil(AntigravityCLI.findExecutable(home: home, systemRoot: systemRoot))

        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        XCTAssertEqual(AntigravityCLI.findExecutable(home: home, systemRoot: systemRoot), latest.appending(path: "agy"))
        let global = installs.appending(path: "global")
        try fm.createSymbolicLink(atPath: global.path, withDestinationPath: "./1.5.25")
        XCTAssertEqual(AntigravityCLI.findExecutable(home: home, systemRoot: systemRoot), global.appending(path: "agy"))

        for executable in [
            systemRoot.appending(path: "usr/local/bin/agy"),
            systemRoot.appending(path: "opt/homebrew/bin/agy"),
            home.appending(path: ".local/bin/agy")
        ] {
            try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: binary, to: executable)
            XCTAssertEqual(AntigravityCLI.findExecutable(home: home, systemRoot: systemRoot), executable)
        }
    }

    func testLoginAndUsageShareOnlyTheirOwnPrivateHome() async throws {
        let cli = try fixture("""
        case "$*" in
          'acp --login --disable-telemetry')
            echo 'Help: https://example.org/docs'
            printf 'Open this link in a browser to log in with Google:\\n\\n  https://accounts.google.com'
            printf '%s\\n' '/o/oauth2/auth?redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&state=example'
            IFS= read -r code
            [ "$code" = 'https://antigravity.google/oauth-callback?code=example&state=example' ]
            touch signed-in
            echo 'Logged in as Test.User@example.org.'
            ;;
          'usage --json')
            [ -e signed-in ]
            echo warning >&2
            printf '{"profile":"%s"}' "${HOME##*/}"
            ;;
          *) exit 1 ;;
        esac
        """)
        var profiles = Set<UUID>()
        for _ in 0..<2 {
            let (codes, input) = AsyncStream.makeStream(of: String.self)
            let result = try await AntigravityLogin(cli: cli).login(prompt: { prompt in
                defer { input.finish() }
                guard case .browser(let url, acceptsPastedCode: true) = prompt else { return XCTFail("Expected browser sign-in") }
                XCTAssertEqual(url.absoluteString, AntigravityCLITests.authorization)
                input.yield(" https://antigravity.google/oauth-callback?code=example&state=example\n")
            }, pastedCode: codes)
            guard case .antigravity(let profile) = result.credential else { return XCTFail("Expected an Antigravity profile") }
            XCTAssertEqual(result.label, "Test.User@example.org")
            XCTAssertEqual(profile.email, result.label)
            XCTAssertTrue(profiles.insert(profile.id).inserted)
            let home = cli.root.appending(path: profile.id.uuidString)
            let attributes = try FileManager.default.attributesOfItem(atPath: home.path)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
            let usage = try await cli.usage(profile: profile.id)
            XCTAssertEqual(String(decoding: usage, as: UTF8.self), #"{"profile":"\#(profile.id.uuidString)"}"#)
        }
    }

    func testGenericSuccessHasNoInventedIdentity() async throws {
        let cli = try fixture("echo '\(Self.authorization)'; read code; echo 'Logged in.'")
        let result = try await AntigravityLogin(cli: cli).login(prompt: { _ in }, pastedCode: Self.code("code"))
        XCTAssertEqual(result.label, ProviderKind.antigravity.displayName)
        XCTAssertNil(result.credential.signInIdentity)
    }

    func testRejectsOldCLIWithoutStartingLogin() async throws {
        let cli = try fixture("exit 1", version: "1.5.21")
        do {
            _ = try await AntigravityLogin(cli: cli).login(prompt: { _ in XCTFail() }, pastedCode: AsyncStream { $0.finish() })
            XCTFail("Accepted an old CLI")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("1.5.22"))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cli.root.path), [])
    }

    func testOnlyOpensCompleteGoogleAuthorizationLinksWithTheExpectedCallback() throws {
        XCTAssertNil(try AntigravityLogin.authorizationURL(in: Data(Self.authorization.utf8)))
        for invalid in [
            Self.authorization.replacingOccurrences(of: "https://", with: "http://"),
            Self.authorization.replacingOccurrences(of: "accounts.google.com", with: "accounts.google.com.attacker.test"),
            Self.authorization.replacingOccurrences(of: "antigravity.google", with: "attacker.test"),
            Self.authorization + "&redirect_uri=https://attacker.test"
        ] {
            XCTAssertThrowsError(try AntigravityLogin.authorizationURL(in: Data((invalid + "\n").utf8)))
        }
    }

    func testRejectedCodeDiscardsProfileAndDoesNotSurfaceOutput() async throws {
        let cli = try fixture("echo '\(Self.authorization)'; read code; echo \"$code\" >&2; exit 1")
        do {
            _ = try await AntigravityLogin(cli: cli).login(prompt: { _ in }, pastedCode: Self.code("private-code"))
            XCTFail("Accepted a failed login")
        } catch {
            XCTAssertFalse(error.localizedDescription.contains("private-code"))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cli.root.path), [])
    }

    func testCancellationWhileWaitingForPasteStopsCLIAndDiscardsProfile() async throws {
        let cli = try fixture("echo '\(Self.authorization)'; read code")
        let (prompts, ready) = AsyncStream.makeStream(of: Void.self)
        let (codes, input) = AsyncStream.makeStream(of: String.self)
        defer { input.finish() }
        let task = Task {
            defer { ready.finish() }
            return try await AntigravityLogin(cli: cli).login(prompt: { _ in ready.yield(()) }, pastedCode: codes)
        }
        var iterator = prompts.makeAsyncIterator()
        _ = await iterator.next()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Accepted cancelled login")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cli.root.path), [])
    }

    func testLoginTimeoutDiscardsProfile() async throws {
        var cli = try fixture("exec sleep 30")
        cli.loginTimeout = .milliseconds(100)
        do {
            _ = try await AntigravityLogin(cli: cli).login(prompt: { _ in XCTFail() }, pastedCode: AsyncStream { $0.finish() })
            XCTFail("Expected timeout")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("timed out"))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cli.root.path), [])
    }

    func testLinkedRootCannotCreateReadOrDeleteOutsideProfiles() async throws {
        let cli = try fixture("echo outside")
        let fm = FileManager.default
        let outside = cli.root.deletingLastPathComponent().appending(path: "outside")
        let id = UUID()
        let foreign = outside.appending(path: id.uuidString)
        try fm.createDirectory(at: foreign, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createSymbolicLink(at: cli.root, withDestinationURL: outside)
        XCTAssertThrowsError(try cli.create(profile: UUID()))
        do {
            _ = try await cli.usage(profile: id)
            XCTFail("Used a linked root")
        } catch {}
        XCTAssertThrowsError(try cli.remove(profile: id))
        XCTAssertTrue(fm.fileExists(atPath: foreign.path))
    }

    func testCLILogLinkSurvivesSignInAndRepeatedUsage() async throws {
        let cli = try fixture("""
        if [ ! -d .gemini ]; then
          mkdir -p .gemini/antigravity-cli/log
          cd .gemini/antigravity-cli
          touch log/cli-20261208_115600.log
          ln -s log/cli-20261208_115600.log cli.log
        fi
        echo '{}'
        """)
        let id = UUID()
        try cli.create(profile: id)
        try cli.markPending(id)
        _ = try await cli.usage(profile: id)
        XCTAssertNoThrow(try cli.accept(id))
        _ = try await cli.usage(profile: id)
        let link = cli.home(id).appending(path: ".gemini/antigravity-cli/cli.log")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "log/cli-20261208_115600.log")
    }

    func testRepeatedUsageKeepsOnlyTheCurrentAndNewestCLILogs() async throws {
        let cli = try fixture("""
        run=$(($(cat runs 2>/dev/null || echo 0) + 1))
        echo "$run" > runs
        mkdir -p .gemini/antigravity-cli/log
        cd .gemini/antigravity-cli
        touch "log/cli-20261208_11560$run.log"
        ln -sfh "log/cli-20261208_11560$run.log" cli.log
        echo '{}'
        """)
        let id = UUID()
        try cli.create(profile: id)
        for _ in 0..<5 { _ = try await cli.usage(profile: id) }
        let log = cli.home(id).appending(path: ".gemini/antigravity-cli/log")
        let names = try FileManager.default.contentsOfDirectory(atPath: log.path).sorted()
        XCTAssertEqual(names.count, 2, "each run removes the logs before the current one: \(names)")
        let link = cli.home(id).appending(path: ".gemini/antigravity-cli/cli.log")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "log/" + names[1])
        XCTAssertNoThrow(try cli.checkHome(cli.home(id)))
    }

    func testAnOverlappingRunKeepsTheLogAnotherRunIsAboutToLink() async throws {
        let cli = try fixture("""
        run=$(($(cat runs 2>/dev/null || echo 0) + 1))
        echo "$run" > runs
        mkdir -p .gemini/antigravity-cli/log
        touch ".gemini/antigravity-cli/log/cli-20261208_11560$run.log"
        if [ "$run" = 1 ]; then
          i=0; while [ ! -e go ] && [ $i -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
        fi
        ln -sfh "log/cli-20261208_11560$run.log" .gemini/antigravity-cli/cli.log
        echo '{}'
        """)
        let id = UUID()
        try cli.create(profile: id)
        let home = cli.home(id)
        let first = Task { try await cli.usage(profile: id) }
        let firstLog = home.appending(path: ".gemini/antigravity-cli/log/cli-20261208_115601.log")
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: firstLog.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        _ = try await cli.usage(profile: id)
        try Data().write(to: home.appending(path: "go"))
        _ = try await first.value
        XCTAssertNoThrow(try cli.checkHome(home), "the first run's log survived the overlapping run")
    }

    func testRejectsUnsafeCLILogLinks() throws {
        let cli = try fixture("exit 1")
        let id = UUID()
        try cli.create(profile: id)
        let home = cli.home(id)
        let directory = home.appending(path: ".gemini/antigravity-cli")
        let log = directory.appending(path: "log")
        let target = "log/cli-20261208_115600.log"
        let file = directory.appending(path: target)
        let link = directory.appending(path: "cli.log")
        let fm = FileManager.default
        try fm.createDirectory(at: log, withIntermediateDirectories: true)
        try Data().write(to: file)
        try Data().write(to: log.appending(path: "cli-other.log"))
        for destination in [
            file.path, "./" + target, "log/../" + target, "log/cli-other.log", "log/cli-20261208_115601.log"
        ] {
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: destination)
            XCTAssertThrowsError(try cli.checkHome(home), destination)
            try fm.removeItem(at: link)
        }
        let other = directory.appending(path: "other.log")
        try fm.createSymbolicLink(atPath: other.path, withDestinationPath: target)
        XCTAssertThrowsError(try cli.checkHome(home))
        try fm.removeItem(at: other)

        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target)
        let misplaced = home.appending(path: "antigravity-cli")
        try fm.moveItem(at: directory, to: misplaced)
        XCTAssertThrowsError(try cli.checkHome(home))
        try fm.moveItem(at: misplaced, to: directory)
        try fm.linkItem(at: file, to: other)
        XCTAssertThrowsError(try cli.checkHome(home))
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: other)
        XCTAssertThrowsError(try cli.checkHome(home))
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertThrowsError(try cli.checkHome(home))
        try fm.removeItem(at: file)
        try fm.moveItem(at: other, to: file)
        let outside = cli.root.appending(path: "outside")
        try fm.moveItem(at: log, to: outside)
        try fm.createSymbolicLink(at: log, withDestinationURL: outside)
        XCTAssertThrowsError(try cli.checkHome(home))
    }

    func testCLIRefusesLinksInsideThePrivateHome() async throws {
        let cli = try fixture("echo outside")
        let id = UUID()
        try cli.create(profile: id)
        let home = cli.root.appending(path: id.uuidString)
        let fm = FileManager.default
        for path in [".gemini", ".gemini/antigravity-cli", ".gemini/antigravity-cli/file"] {
            let link = home.appending(path: path)
            try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: link, withDestinationURL: cli.root.deletingLastPathComponent())
            do {
                _ = try await cli.usage(profile: id)
                XCTFail("Followed \(path)")
            } catch {}
            try fm.removeItem(at: link)
        }
    }

    @MainActor
    func testLaunchRemovesOnlyAnInterruptedSignIn() async throws {
        let cli = try fixture("echo '\(Self.authorization)'; read code; echo 'Logged in.'")
        let defaults = isolatedDefaults()
        let store = AccountStore(defaults: defaults, vault: InMemoryCredentialVault(), removeProfile: cli.remove(profile:))
        let saved = UUID()
        try cli.create(profile: saved)
        try cli.markPending(saved)
        try store.add(kind: .antigravity, label: "Saved", credential: .antigravity(.init(id: saved, email: nil)))
        let unrelated = UUID()
        let fm = FileManager.default
        try fm.createDirectory(at: cli.root.appending(path: unrelated.uuidString), withIntermediateDirectories: false)
        _ = try await AntigravityLogin(cli: cli).login(prompt: { _ in }, pastedCode: Self.code("code"))
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: AccountStore.storageKey))) as? [Any])
        stored.append(["antigravityProfile": ["id": "invalid"]])
        defaults.set(Data("corrupt".utf8), forKey: AccountStore.storageKey)
        cli.recoverInterruptedSignIns(defaults: defaults)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: cli.root.path).count, 3)
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: AccountStore.storageKey)
        cli.recoverInterruptedSignIns(defaults: defaults)
        defaults.removeObject(forKey: AccountStore.storageKey)
        cli.recoverInterruptedSignIns(defaults: defaults)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: cli.root.path)), [saved.uuidString, unrelated.uuidString])
    }

    func testRemovalStopsAnActiveReadAndLaterReadsCannotRecreateTheProfile() async throws {
        let cli = try fixture("touch running; exec sleep 30")
        let profile = UUID()
        try cli.create(profile: profile)
        let home = cli.root.appending(path: profile.uuidString)
        let marker = home.appending(path: "running")
        let read = Task { try await cli.usage(profile: profile) }
        defer { read.cancel() }
        let deadline = ContinuousClock.now + .seconds(3)
        while !FileManager.default.fileExists(atPath: marker.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        try cli.remove(profile: profile)
        if case .success = await read.result { XCTFail("Removed profile returned usage") }
        try cli.remove(profile: profile)
        do {
            _ = try await cli.usage(profile: profile)
            XCTFail("Read a removed profile")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .signInExpired(.antigravity))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.path))
    }
}
