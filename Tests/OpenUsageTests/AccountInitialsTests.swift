import XCTest
@testable import OpenUsage

final class AccountInitialsTests: XCTestCase {
    func testTagIsTheFirstLetterOfTheFirstAndLastWord() {
        XCTAssertEqual(AccountInitials.tag(for: "Attention Machine 1"), "A1")
        XCTAssertEqual(AccountInitials.tag(for: "rob@sunstory.com"), "R")
        XCTAssertEqual(AccountInitials.tag(for: "Personal"), "P")
        XCTAssertEqual(AccountInitials.tag(for: "  side   project  "), "SP")
        XCTAssertEqual(AccountInitials.tag(for: ""), "")
    }

    func testEveryAccountOfAProviderWithSeveralCarriesItsInitials() {
        let registry = WidgetRegistry(providers: [
            Provider(id: "claude@1", kind: .claude, accountLabel: "Personal"),
            Provider(id: "claude@2", kind: .claude, accountLabel: "Attention Machine 1"),
            Provider(id: "codex@1", kind: .codex, accountLabel: "rob@sunstory.com"),
        ], descriptors: [])

        XCTAssertEqual(registry.providers.map(\.badge), ["P", "A1", nil])
        XCTAssertEqual(registry.provider(id: "claude@2")?.badge, "A1")
    }

    func testCollidingInitialsKeepExistingUniqueBadgesAndDisambiguateOnlyWithinTheProvider() {
        let registry = WidgetRegistry(providers: [
            Provider(id: "a", kind: .claude, accountLabel: "Personal"),
            Provider(id: "b", kind: .claude, accountLabel: "Projects"),
            Provider(id: "c", kind: .claude, accountLabel: "Private Research"),
            Provider(id: "d", kind: .claude, accountLabel: "1"),
            Provider(id: "e", kind: .codex, accountLabel: "Personal"),
        ], descriptors: [])
        // PR and 1 already belong to other accounts.
        XCTAssertEqual(registry.providers.map(\.badge), ["PE", "2", "PR", "1", nil])
    }

    func testAWhitespaceCharacterCannotDistinguishTwoBadges() {
        let accounts = ["Pro Max", "PM", "P M"].map { Provider(id: $0, kind: .claude, accountLabel: $0) }
        let badges = AccountInitials.badges(for: accounts)
        XCTAssertEqual(accounts.map { badges[$0.id] }, ["PR", "P", "PM"])
    }

    func testIndistinguishableAccountsGetDistinctNumbersInCreationOrder() {
        let accounts = ["b", "a"].map { Provider(id: $0, kind: .claude, accountLabel: "Work") }
        XCTAssertEqual(AccountInitials.badges(for: accounts), ["b": "1", "a": "2"])
    }
}
