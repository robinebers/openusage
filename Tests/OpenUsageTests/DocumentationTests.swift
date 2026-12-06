import XCTest
@testable import OpenUsage

/// The repository's pages, read from the checkout the tests were built from.
enum RepositoryPage {
    static func text(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    /// The page's first fenced block in `language`.
    static func fencedBlock(_ language: String, in path: String) throws -> String {
        let afterFence = try XCTUnwrap(text(path).components(separatedBy: "```\(language)\n").dropFirst().first)
        return try XCTUnwrap(afterFence.components(separatedBy: "\n```").first)
    }
}

/// The pages that list every provider. When one of these fails, the page is behind the code: fix the page.
final class DocumentationTests: XCTestCase {
    func testTheReadmeAndTheProvidersPageHaveEveryProvider() throws {
        let readme = try RepositoryPage.text("README.md")
        let sections = try RepositoryPage.text("docs/providers.md").components(separatedBy: "\n")
        for name in ProviderKind.allCases.map(\.displayName) {
            XCTAssertTrue(readme.contains("**[\(name)](docs/providers.md#"), "README.md, Supported Providers: no \(name)")
            XCTAssertTrue(sections.contains { $0.hasPrefix("| \(name) | ") }, "docs/providers.md: no table row for \(name)")
            XCTAssertTrue(sections.contains("## \(name)"), "docs/providers.md: no section for \(name)")
        }
    }

    /// Scripts read these keys, so the page's Resources table is their record: a kind or a key that is added,
    /// renamed, or dropped in code fails here until the page says the same.
    @MainActor
    func testTheCommandLinePageListsEachKindsResourceKeys() throws {
        func row(_ account: Account) -> ResourceRow {
            let keys = AccountProviderRuntime.widgetDescriptors(for: account).compactMap(\.limitResource).map(\.key)
            return (account.kind.rawValue, keys.sorted())
        }
        var exported = Dictionary(uniqueKeysWithValues: ProviderKind.allCases.map { kind in
            (kind.displayName, row(Account(kind: kind, label: kind.displayName)))
        })
        exported["Copilot organization"] = row(Account(kind: .copilot, label: "acme", organization: "acme"))
        let documented = try documentedResources()

        XCTAssertEqual(documented.keys.sorted(), exported.keys.sorted(), "docs/cli.md, Resources: the rows")
        for (name, row) in exported {
            XCTAssertEqual(documented[name]?.kind, row.kind, "docs/cli.md, Resources: the kind of \(name)")
            XCTAssertEqual(documented[name]?.keys, row.keys, "docs/cli.md, Resources: the keys of \(name)")
        }
    }

    private typealias ResourceRow = (kind: String, keys: [String])

    /// `| Claude | `claude` | `weekly`, `session` |` reads as Claude: claude, [session, weekly].
    private func documentedResources() throws -> [String: ResourceRow] {
        let table = try XCTUnwrap(RepositoryPage.text("docs/cli.md").components(separatedBy: "### Resources\n").last)
        let rows = table.components(separatedBy: "\n").drop { !$0.hasPrefix("|") }.prefix { $0.hasPrefix("|") }.dropFirst(2)
        return Dictionary(uniqueKeysWithValues: rows.map { row in
            let cells = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            let code = { (cell: String) in cell.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element) }
            return (cells[0], (code(cells[1]).joined(), code(cells[2]).sorted()))
        })
    }
}
