import AppKit
import XCTest
@testable import OpenUsage

@MainActor
final class MenuBarContentTests: XCTestCase {
    private let personal = Provider(id: "claude@1", kind: .claude, accountLabel: "Personal")
    private let chatGPT = Provider(id: "codex@1", kind: .codex, accountLabel: "ChatGPT")

    private func limit(_ title: String, used: Double) -> WidgetData {
        WidgetData(title: title, kind: .percent, used: used, limit: 100)
    }

    private func account(_ provider: Provider, _ lines: WidgetData...) -> DashboardAccount {
        DashboardAccount(provider: provider, lines: lines.map { data in
            DashboardLine(
                descriptor: WidgetDescriptor(provider: provider, key: data.title, metricLabel: data.title, sample: data),
                data: data
            )
        })
    }

    private func remaining(_ title: String, used: Double) -> WidgetData {
        var data = limit(title, used: used)
        data.displayMode = .remaining
        return data
    }

    private func sevenLimits() -> DashboardAccount {
        account(personal, limit("A", used: 99), limit("B", used: 98), limit("C", used: 97), limit("D", used: 96),
                limit("E", used: 95), limit("F", used: 94), limit("G", used: 93))
    }

    private func strip(_ accounts: [DashboardAccount], selected: Set<String> = [],
                       width: CGFloat = .infinity) -> MenuBarContent {
        let items = MenuBarContentBuilder.items(accounts: accounts, selected: selected)
        return MenuBarContent(items: items, availableWidth: width)
    }

    private func visible(_ content: MenuBarContent) -> [MenuBarContent.Item] {
        MenuBarStripLayout.columns(for: content).flatMap(\.items)
    }

    func testOnlyCheckedReadingsAppearEvenWhenOtherLimitsRunLow() {
        let quiet = account(personal, limit("Weekly", used: 10))
        let low = account(chatGPT, limit("Session", used: 96))
        let selected: Set<String> = ["claude@1.Weekly"]
        XCTAssertEqual(strip([quiet, low], selected: selected), strip([quiet], selected: selected))
        XCTAssertTrue(strip([quiet, low]).isEmpty)
        XCTAssertEqual(strip([quiet, low], selected: selected.union(["codex@1.Session"])).items.map(\.id),
                       ["claude@1.Weekly", "codex@1.Session"])
    }

    func testAccountLimitCountsSeparateAccountsOfOneProviderAndUnifiedAccountsOnce() {
        let first = account(personal, limit("Weekly", used: 15))
        let work = account(Provider(id: "claude@2", kind: .claude), limit("Weekly", used: 85))
        let other = account(chatGPT, limit("Session", used: 50))
        let accounts = [first, work, other]
        let selected = Set(accounts.flatMap(\.lines).map(\.id))
        let separate = MenuBarContentBuilder.items(accounts: accounts, selected: selected, limit: .upToTwo)
        XCTAssertEqual(separate.map(\.provider.id), [personal.id, work.id])

        let unified = DashboardAccount.unifying([first, work])
        let together = MenuBarContentBuilder.items(accounts: [unified, other], selected: selected, limit: .upToTwo)
        XCTAssertEqual(together.map(\.provider.id), [unified.id, chatGPT.id])
    }

    func testAFullMenuBarKeepsTheFirstCheckedReadingsInDashboardOrder() {
        let accounts = [account(personal, limit("Weekly", used: 10)), account(chatGPT, limit("Session", used: 96), limit("Other", used: 98))]
        let result = strip(accounts, selected: ["claude@1.Weekly", "codex@1.Session"], width: 100)
        XCTAssertEqual(visible(result).map(\.id), ["claude@1.Weekly"])
        XCTAssertTrue(result.accessibilityText.contains("Session 96%"))
    }

    func testSpentSelectionsRemainVisibleAndAnEmptySelectionUsesTheAppIcon() {
        let accounts = [account(personal, limit("Quiet", used: 10), limit("Spent", used: 100), limit("Low", used: 90))]
        let selected: Set<String> = ["claude@1.Quiet", "claude@1.Spent"]
        XCTAssertEqual(strip(accounts, selected: selected).items.map(\.label), ["Quiet", "Spent"])
        XCTAssertTrue(strip(accounts).isEmpty)
        XCTAssertNil(MenuBarStripRenderer.image(for: strip([])))
    }

    func testIndependentReadingsKeepTheirNamesAndAnUnavailableSlot() throws {
        var missing = limit("Session", used: 30)
        missing.hasData = false
        let accounts = [account(personal, missing, limit("Weekly", used: 45), limit("Fable", used: 5)),
                        account(Provider(id: "claude@2", kind: .claude, badge: "W"), limit("Weekly", used: 41))]
        let content = strip(accounts, selected: Set(accounts.flatMap(\.lines).map(\.id)), width: 400)
        XCTAssertEqual(content.items.first?.value, "—")
        let columns = MenuBarStripLayout.columns(for: content)
        XCTAssertEqual(columns.map { $0.items.count }, [2, 1, 1])
        XCTAssertTrue(content.accessibilityText.contains("Session —"))
        XCTAssertEqual(columns.compactMap(\.mark?.id), ["claude@1", "claude@2"])
        XCTAssertEqual(columns.last?.mark?.badge, "W")
        let image = try XCTUnwrap(MenuBarStripRenderer.image(for: content))
        XCTAssertLessThanOrEqual(image.size.height, 22)
        XCTAssertTrue(image.isTemplate)
    }

    func testValuesFollowUsedOrLeftInTheSamePair() {
        let account = account(personal, limit("Session", used: 90), remaining("Weekly", used: 75))
        let numbers = strip([account], selected: Set(account.lines.map(\.id)))
        XCTAssertEqual(numbers.items.map(\.value), ["90%", "25%"])
        XCTAssertTrue(numbers.accessibilityText.contains("Weekly 25%"))
    }

    func testOnlyTheLastUnpairedValueIsLarge() {
        let account = sevenLimits()
        for count in 1...account.lines.count {
            let ids = account.lines.prefix(count).map(\.id)
            let content = strip([account], selected: Set(ids))
            let columns = MenuBarStripLayout.columns(for: content)
            XCTAssertEqual(columns.flatMap(\.items).map(\.id), ids)
            XCTAssertEqual(columns.compactMap(\.mark?.id), [personal.id])
            XCTAssertEqual(columns.count, (count + 1) / 2)
            for (index, column) in columns.enumerated() {
                let single = !count.isMultiple(of: 2) && index == columns.count - 1
                XCTAssertEqual(column.items.count, single ? 1 : 2)
                XCTAssertEqual(column.font.pointSize, single ? 12 : 9)
            }
        }
    }

    func testTwoAntigravityAccountsKeepAllFiveValuesInThreeColumns() throws {
        let providers = WidgetRegistry(providers: [
            Provider(id: "a", kind: .antigravity, accountLabel: "rob@alpha.example"),
            Provider(id: "b", kind: .antigravity, accountLabel: "rob@beta.example"),
        ], descriptors: []).providers
        let accounts = [
            account(providers[0], remaining("Gemini Weekly", used: 0)),
            account(providers[1], remaining("Gemini 5h", used: 11), remaining("Gemini Weekly", used: 3),
                    remaining("Claude/GPT 5h", used: 0), remaining("Claude/GPT Weekly", used: 0)),
        ]
        let selected = Set(accounts.flatMap(\.lines).map(\.id))
        let full = strip(accounts, selected: selected, width: 164)
        XCTAssertTrue(full.accessibilityText.contains("Claude/GPT Weekly 100%"))
        let columns = MenuBarStripLayout.columns(for: full)
        XCTAssertEqual(columns.map { $0.items.map(\.value) }, [["100%"], ["89%", "97%"], ["100%", "100%"]])
        XCTAssertEqual(columns.compactMap(\.mark?.badge), ["RA", "RB"])
        let image = try XCTUnwrap(MenuBarStripRenderer.image(for: full))
        XCTAssertLessThanOrEqual(image.size.width, 160)
        XCTAssertLessThanOrEqual(image.size.height, 22)

        let narrow = strip(accounts, selected: selected, width: 110)
        XCTAssertLessThan(visible(narrow).count, full.items.count)
        XCTAssertEqual(narrow.accessibilityText, full.accessibilityText)
        let icon = strip(accounts, selected: selected, width: 0)
        XCTAssertTrue(visible(icon).isEmpty)
        XCTAssertEqual(icon.accessibilityText, full.accessibilityText)
        XCTAssertEqual(MenuBarStripRenderer.image(for: icon)?.accessibilityDescription, icon.accessibilityText)
    }

    func testChangingTitlesOnlyChangesTheAccessibleDescription() throws {
        let short = account(personal, limit("A", used: 10), limit("B", used: 20), limit("C", used: 30))
        let long = account(personal, limit("Gemini Weekly", used: 10), limit("Claude/GPT 5h", used: 20),
                           limit("Gemini 5h", used: 30))
        let images = try [short, long].map { account in
            let content = strip([account], selected: Set(account.lines.map(\.id)))
            return try XCTUnwrap(MenuBarStripRenderer.image(for: content))
        }
        XCTAssertNotEqual(images[0].accessibilityDescription, images[1].accessibilityDescription)
        let first = try XCTUnwrap(images[0].tiffRepresentation)
        let second = try XCTUnwrap(images[1].tiffRepresentation)
        XCTAssertTrue(first == second, "Reading titles must never change the visible menu bar image")
    }

    func testNarrowSpaceCanFitAPairEvenWhenTheLargeFirstValueWouldNotFit() throws {
        let readings = account(personal, limit("Session", used: 100), limit("Weekly", used: 90))
        let selected = Set(readings.lines.map(\.id))
        let pair = strip([readings], selected: selected)
        let width = try XCTUnwrap(MenuBarStripLayout.columns(for: pair).first?.totalWidth)
        XCTAssertEqual(visible(strip([readings], selected: selected, width: width)), pair.items)
        XCTAssertTrue(visible(strip([readings], selected: [readings.lines[0].id], width: width)).isEmpty)
    }

    func testWideSecondValueLeavesRoomForTheFirstAtFullSize() throws {
        let items = [
            MenuBarContent.Item(id: "1", provider: personal, label: "Weekly", value: "95%"),
            MenuBarContent.Item(id: "2", provider: personal, label: "Spend", value: "$123,456,789.99"),
            MenuBarContent.Item(id: "3", provider: personal, label: "Session", value: "22%"),
        ]
        let first = MenuBarContent(items: [items[0]])
        let width = try XCTUnwrap(MenuBarStripLayout.columns(for: first).first?.totalWidth)
        let content = MenuBarContent(items: items, availableWidth: width)
        XCTAssertEqual(visible(content), [items[0]])
        XCTAssertLessThanOrEqual(try XCTUnwrap(MenuBarStripRenderer.image(for: content)).size.width, width)
    }

    func testAvailableWidthUsesTheButtonPositionAndStopsAtTheNotchOrScreenEdge() {
        let screen = CGRect(x: -1600, y: 0, width: 1600, height: 1000)
        let right = CGRect(x: -720, y: 970, width: 720, height: 30)
        XCTAssertEqual(MenuBarStripLayout.availableWidth(rightEdge: -200, screen: screen, rightOfNotch: right), 496)
        XCTAssertEqual(MenuBarStripLayout.availableWidth(rightEdge: -200, screen: screen, rightOfNotch: nil), 1376)
        XCTAssertEqual(MenuBarStripLayout.availableWidth(rightEdge: -780, screen: screen, rightOfNotch: right), 0)
    }

    func testNarrowerLayoutsPreserveOrderAndFitTheAvailableWidth() throws {
        let accounts = [sevenLimits(), account(chatGPT, limit("Quiet", used: 20))]
        let ids = accounts.flatMap(\.lines).map(\.id)
        for width in [80, 135, 248, 400] {
            let content = strip(accounts, selected: Set(ids), width: CGFloat(width))
            let shown = visible(content).map(\.id)
            XCTAssertEqual(shown, Array(ids.prefix(shown.count)))
            XCTAssertLessThanOrEqual(try XCTUnwrap(MenuBarStripRenderer.image(for: content)).size.width, CGFloat(width))
        }
    }

    func testBalanceKeepsItsDollarValueAndFullAccessibleName() {
        let provider = Provider(id: "openrouter", kind: .openrouter)
        let descriptor = WidgetDescriptor.values(key: "balance", provider: provider, title: "Balance")
        var data = descriptor.sample
        data.values = [MetricValue(number: 12, kind: .dollars)]
        let account = DashboardAccount(provider: provider, lines: [DashboardLine(descriptor: descriptor, data: data)])
        let content = strip([account], selected: [descriptor.id])
        XCTAssertEqual(content.items.map(\.value), ["$12"])
        XCTAssertEqual(content.accessibilityText, "\(provider.fullName) Balance $12")
    }
}
