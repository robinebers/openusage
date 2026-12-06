import Foundation
import XCTest
@testable import OpenUsage

@MainActor
final class CommandLineToolInstallerTests: XCTestCase {
    private typealias Fixture = (root: URL, source: String, destination: String)

    /// Every privileged step an installer from `installer(_:privileged:)` asked for.
    private var operations: [CommandLineToolInstaller.Operation] = []

    /// A bundled helper and the path its link goes to, in a folder of their own that the test removes.
    private func fixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("OpenUsage.app/Contents/Helpers/openusage")
        let destination = root.appendingPathComponent("bin/openusage")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: source)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (root, source.path, destination.path)
    }

    /// An installer whose privileged step is `privileged`: by default, what the script does as root, done with
    /// the test's own permissions.
    private func installer(
        _ fixture: Fixture,
        privileged: @escaping @MainActor (CommandLineToolInstaller.Operation, String, String) -> CommandLineToolInstaller.OperationResult = { operation, source, destination in
            do {
                switch operation {
                case .install(let replacing):
                    try FileManager.default.createDirectory(atPath: (destination as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    if replacing != nil { try FileManager.default.removeItem(atPath: destination) }
                    try FileManager.default.createSymbolicLink(atPath: destination, withDestinationPath: source)
                case .uninstall:
                    try FileManager.default.removeItem(atPath: destination)
                }
                return .success
            } catch {
                return .failure("\(error.localizedDescription)")
            }
        }
    ) -> CommandLineToolInstaller {
        CommandLineToolInstaller(sourcePath: fixture.source, destinationPath: fixture.destination) { operation, source, destination in
            self.operations.append(operation)
            return privileged(operation, source, destination)
        }
    }

    private func makeBinDirectory(_ fixture: Fixture) throws {
        try FileManager.default.createDirectory(atPath: (fixture.destination as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    }

    func testInstallAndUninstallOwnSymlink() throws {
        let installer = installer(try fixture())

        XCTAssertEqual(installer.status, .notInstalled)
        installer.install()
        XCTAssertEqual(installer.status, .installed)
        installer.uninstall()
        XCTAssertEqual(installer.status, .notInstalled)
    }

    func testALinkFromAnotherCopyOfOpenUsageIsReplacedOnInstall() throws {
        for other in ["Applications/OpenUsage.app", "Downloads/OpenUsage 0.7.16.app", "moved-away/OpenUsage.app"] {
            let fixture = try fixture()
            let otherHelper = fixture.root.appendingPathComponent("\(other)/Contents/Helpers/openusage").path
            if !other.hasPrefix("moved-away") {
                try FileManager.default.createDirectory(atPath: (otherHelper as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try Data().write(to: URL(fileURLWithPath: otherHelper))
            }
            try makeBinDirectory(fixture)
            try FileManager.default.createSymbolicLink(atPath: fixture.destination, withDestinationPath: otherHelper)
            operations = []
            let installer = installer(fixture)

            XCTAssertEqual(installer.status, .linkedToAnotherCopy(otherHelper), other)
            installer.install()
            XCTAssertEqual(operations, [.install(replacing: otherHelper)], other)
            XCTAssertEqual(installer.status, .installed, other)
            XCTAssertNil(installer.errorMessage, other)
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: fixture.destination), fixture.source, other)
        }
    }

    func testAFailedInstallOverAnotherCopysLinkKeepsTheStatusAndReportsTheError() throws {
        let fixture = try fixture()
        let otherHelper = fixture.root.appendingPathComponent("Applications/OpenUsage.app/Contents/Helpers/openusage").path
        try makeBinDirectory(fixture)
        try FileManager.default.createSymbolicLink(atPath: fixture.destination, withDestinationPath: otherHelper)
        let installer = installer(fixture) { _, _, _ in .failure("x") }

        installer.install()

        XCTAssertEqual(installer.status, .linkedToAnotherCopy(otherHelper), "the link did not change, so the footer must show the error, not the notice")
        XCTAssertEqual(installer.errorMessage, "Couldn't install the terminal helper: x")
    }

    func testAForeignLinkOrFileIsAConflictNeverClaimedOverwrittenOrRemoved() throws {
        let fixture = try fixture()
        try makeBinDirectory(fixture)
        let files = FileManager.default
        func link(to target: String) -> (name: String, plant: () throws -> Void, found: () throws -> String) {
            (target, { try files.createSymbolicLink(atPath: fixture.destination, withDestinationPath: target) },
             { try files.destinationOfSymbolicLink(atPath: fixture.destination) })
        }
        let cases = [
            link(to: fixture.root.appendingPathComponent("Applications/Usage.app/Contents/Helpers/openusage").path),
            link(to: "/tmp/another-openusage"),
            ("foreign", { try Data("foreign".utf8).write(to: URL(fileURLWithPath: fixture.destination)) },
             { try String(contentsOfFile: fixture.destination, encoding: .utf8) })
        ]
        for (name, plant, found) in cases {
            try? files.removeItem(atPath: fixture.destination)
            try plant()
            operations = []
            let installer = installer(fixture)

            XCTAssertEqual(installer.status, .conflict, name)
            installer.install()
            XCTAssertNotNil(installer.errorMessage, name)
            installer.uninstall()
            XCTAssertEqual(operations, [], name)
            XCTAssertEqual(try found(), name, name)
        }
    }

    func testTheHelperRuleNamesOnlyOpenUsageBundles() {
        let helpers = [
            "/Applications/OpenUsage.app/Contents/Helpers/openusage",
            "/Users/me/Dev/openusage/dist/OpenUsage.app/Contents/Helpers/openusage",
            "/Applications/OpenUsage Beta.app/Contents/Helpers/openusage"
        ]
        let others = [
            "/Applications/OpenUsage.app/Contents/MacOS/openusage",
            "/Applications/Usage.app/Contents/Helpers/openusage",
            "/opt/homebrew/bin/openusage",
            "Contents/Helpers/openusage"
        ]
        for path in helpers { XCTAssertTrue(CommandLineToolInstaller.isOpenUsageHelper(path), path) }
        for path in others { XCTAssertFalse(CommandLineToolInstaller.isOpenUsageHelper(path), path) }
    }

    func testTheScriptLinksRefusesAnExistingPathOrAChangedLinkAndNeverWritesThroughAPlantedLink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("open usage's \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("OpenUsage.app/Contents/Helpers/openusage").path
        let other = root.appendingPathComponent("Other OpenUsage.app/Contents/Helpers/openusage").path
        let destination = root.appendingPathComponent("bin/openusage").path
        try FileManager.default.createDirectory(atPath: (source as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: source))
        func run(_ operation: CommandLineToolInstaller.Operation) throws -> Int32 {
            let shell = Process()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = ["-c", CommandLineToolInstaller.shellCommand(for: operation, source: source, destination: destination)]
            shell.standardError = FileHandle.nullDevice
            try shell.run()
            shell.waitUntilExit()
            return shell.terminationStatus
        }

        XCTAssertEqual(try run(.install(replacing: nil)), 0)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination), source, "install creates the link")
        XCTAssertEqual(try run(.install(replacing: nil)), 73, "install refuses an existing path")

        XCTAssertEqual(try run(.install(replacing: other)), 73, "replace refuses a link that changed")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination), source)
        try FileManager.default.removeItem(atPath: destination)
        try FileManager.default.createSymbolicLink(atPath: destination, withDestinationPath: other)
        XCTAssertEqual(try run(.install(replacing: other)), 0)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination), source, "replace points another copy's link here")
        XCTAssertEqual(try run(.uninstall), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination))

        let planted = root.appendingPathComponent("planted").path
        try FileManager.default.createDirectory(atPath: planted, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: destination, withDestinationPath: planted)
        XCTAssertNotEqual(try run(.install(replacing: nil)), 0, "install over a planted directory link fails")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: planted), [], "nothing is written through the planted link")
        XCTAssertEqual(try run(.install(replacing: planted)), 0, "a replace whose link matches swaps the link itself")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination), source)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: planted), [], "the swap never writes into the directory the link named")
    }

    func testMissingHelperIsReportedWithoutAskingForAuthorization() throws {
        let fixture = try fixture()
        try FileManager.default.removeItem(atPath: fixture.source)
        let installer = installer(fixture)

        installer.install()
        XCTAssertEqual(operations, [])
        XCTAssertEqual(installer.status, .notInstalled)
        XCTAssertNotNil(installer.errorMessage)
    }
}
