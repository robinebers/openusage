import XCTest
@testable import OpenUsage

@MainActor
final class DashboardMenusTests: XCTestCase {
    private let claude = Provider(id: "claude@1", kind: .claude, accountLabel: "Personal")
    private let claudeLinks: [DashboardCommand?] = ProviderKind.claude.links.map { .open($0.url) }

    private func commands(_ sections: DashboardMenus.Sections) -> [[DashboardCommand?]] {
        sections.map { $0.map(\.command) }
    }

    private var account: DashboardAccount { DashboardAccount(provider: claude, lines: []) }

    func testTheProviderMenuRefreshesManagesSharesEveryAccountAndOpensTheLinks() {
        let sole = DashboardMenus.provider(DashboardFamily(id: "claude", provider: claude, accounts: [account]))
        XCTAssertEqual(commands(sole), [[.refresh(["claude@1"])], [.manageAccounts], [.shareScreenshot(["claude@1"])], claudeLinks],
                       "a one-account card's header has the provider's menu too")

        let other = Provider(id: "claude@2", kind: .claude, accountLabel: "AM 1")
        let family = DashboardFamily(id: "claude", provider: claude, accounts: [account, DashboardAccount(provider: other, lines: [])])

        XCTAssertEqual(commands(DashboardMenus.provider(family)), [
            [.refresh(["claude@1", "claude@2"])],
            [.manageAccounts, .unifyAccounts(.claude, true)],
            [.shareScreenshot(["claude@1", "claude@2"])],
            claudeLinks,
        ])
    }

    func testOnlyClaudeAndChatGPTCardsOfferUnifyMultipleAccounts() {
        func unifyItems(_ kind: ProviderKind) -> [DashboardMenuItem] {
            let accounts = (1...2).map { DashboardAccount(provider: Provider(id: "\(kind.rawValue)@\($0)", kind: kind, accountLabel: "\($0)"), lines: []) }
            return DashboardMenus.provider(DashboardFamily(id: kind.rawValue, provider: accounts[0].provider, accounts: accounts))
                .flatMap { $0 }.filter { $0.title == "Unify Multiple Accounts" }
        }
        XCTAssertEqual(unifyItems(.codex).map(\.command), [.unifyAccounts(.codex, true)])
        for kind in ProviderKind.allCases where kind != .claude && kind != .codex {
            XCTAssertEqual(unifyItems(kind), [], "\(kind.displayName) has no Unify Multiple Accounts")
        }
    }

    func testOpenRouterOllamaAndZaiCardsLinkToTheirCreditsAndAPIKeys() {
        func links(_ kind: ProviderKind) -> [DashboardMenuItem]? {
            let provider = Provider(id: "\(kind.rawValue)@1", kind: kind, accountLabel: "Personal")
            return DashboardMenus.provider(DashboardFamily(id: kind.rawValue, provider: provider, accounts: [DashboardAccount(provider: provider, lines: [])])).last
        }
        func item(_ title: String, _ url: String) -> DashboardMenuItem {
            DashboardMenuItem(title: title, command: .open(URL(string: url)!))
        }
        XCTAssertEqual(links(.openrouter), [
            item("Status Page", "https://status.openrouter.ai/"),
            item("Usage Dashboard", "https://openrouter.ai/activity"),
            item("Credits", "https://openrouter.ai/settings/credits")
        ])
        XCTAssertEqual(links(.ollama), [
            item("Usage Dashboard", "https://ollama.com/settings"),
            item("API Keys", "https://ollama.com/settings/keys")
        ])
        XCTAssertEqual(links(.zai), [
            item("Usage Dashboard", "https://z.ai/manage-apikey/coding-plan/personal/my-plan"),
            item("API Keys", "https://z.ai/manage-apikey/apikey-list")
        ])
    }

    func testACopilotOrganizationRowOpensItsBillingAndTheCardKeepsThePersonalPage() {
        let organization = Account(kind: .copilot, label: "acme", organization: "acme").provider
        let seat = Account(kind: .copilot, label: "Personal").provider
        let family = DashboardFamily(id: "copilot", provider: organization, accounts: [
            DashboardAccount(provider: organization, lines: []), DashboardAccount(provider: seat, lines: []),
        ])

        XCTAssertEqual(DashboardMenus.account(family.accounts[0], status: nil).last, [
            DashboardMenuItem(title: "Organization Billing", command: .open(URL(string: "https://github.com/organizations/acme/settings/billing")!)),
        ])
        XCTAssertEqual(DashboardMenus.account(family.accounts[1], status: nil).last?.map(\.title), ["Share Screenshot"])
        XCTAssertEqual(DashboardMenus.provider(family).last, [
            DashboardMenuItem(title: "Status Page", command: .open(URL(string: "https://www.githubstatus.com/")!)),
            DashboardMenuItem(title: "Usage Dashboard", command: .open(URL(string: "https://github.com/settings/billing")!)),
        ])
    }

    func testZaiMenusLinkToTheAccountScopeAndKeepBothScopesOnAMixedCard() throws {
        let scope = try XCTUnwrap(ZAITeamScope(organizationID: "org", projectID: "project"))
        let personal = DashboardAccount(provider: Account(kind: .zai, label: "Personal").provider, lines: [])
        let team = DashboardAccount(provider: Account(kind: .zai, label: "Team", zaiTeam: scope).provider, lines: [])
        let personalLinks: [DashboardCommand?] = ProviderKind.zai.links.map { .open($0.url) }
        let teamLink: DashboardCommand = .open(try XCTUnwrap(URL(string: "https://z.ai/manage-apikey/coding-plan/team/my-plan")))
        let teamOnly = DashboardFamily(id: "zai", provider: team.provider, accounts: [team])
        let mixed = DashboardFamily(id: "zai", provider: personal.provider, accounts: [personal, team])
        XCTAssertEqual(commands(DashboardMenus.provider(teamOnly)).last, [teamLink])
        XCTAssertEqual(commands(DashboardMenus.provider(mixed)).last, personalLinks + [teamLink])
        XCTAssertEqual(commands(DashboardMenus.account(team, status: nil)).last, [teamLink])
        XCTAssertEqual(commands(DashboardMenus.account(personal, status: nil)).last, [.shareScreenshot([personal.id])])
        XCTAssertEqual(team.provider.widgetDescriptors.map(\.key), ["session", "weekly"])
        XCTAssertEqual(personal.provider.widgetDescriptors.map(\.key), ["session", "weekly", "webSearches", "rateLimitResets"])
    }

    func testTheMenuBarShortcutReflectsSelectionAndIsSeparateFromHide() {
        let hide = DashboardMenuItem(title: "Hide", command: .hide(["claude@1.weekly"]), systemImage: "eye.slash")
        XCTAssertEqual(DashboardMenus.metric(["claude@1.weekly"], inMenuBar: false), [
            DashboardMenuItem(title: "Show in Menu Bar", command: .showInMenuBar(["claude@1.weekly"], true), isChecked: false), hide,
        ])
        XCTAssertEqual(DashboardMenus.metric(["claude@1.weekly"], inMenuBar: true), [
            DashboardMenuItem(title: "Show in Menu Bar", command: .showInMenuBar(["claude@1.weekly"], false), isChecked: true), hide,
        ])
    }

    func testTheAccountMenuKeepsItsActionsWhenShowingAStatus() {
        let menu = DashboardMenus.account(account, status: nil)
        XCTAssertEqual(commands(menu), [
            [.refresh(["claude@1"]), .rename("claude@1"), .editAccount("claude@1")],
            [.shareScreenshot(["claude@1"])],
        ])
        let message = "Couldn't refresh. Check your connection."
        XCTAssertEqual(DashboardMenus.account(account, status: message), [[DashboardMenuItem(title: message)]] + menu)
    }
}
