import XCTest
@testable import OpenUsage

final class CursorModelFamilyTests: XCTestCase {
    func testEffortAndSpeedVariantsKeepTheirModelAndVersion() {
        let cases = [
            "Grok 5": ["grok-5-beta", "grok-5-beta-low", "grok-5-beta-medium", "grok-5-beta-high", "grok-5-beta-max"],
            "Grok 4.7": ["grok-4.7", "grok-4.7-low-fast", "Grok 4.7 (Auto Balance)"],
            "Grok 4.20": ["grok-4.20"],
            "Claude Opus 4.6": [
                "claude-4.6-opus-high-thinking", "claude-4.6-opus-max-thinking-fast", "claude-4-6-opus", "claude-opus-4-6"
            ],
            "Claude Sonnet 4.5": ["claude-4.5-sonnet", "claude-4.5-sonnet-thinking"],
            "Claude Opus 4.8": ["claude-opus-4-8-thinking-max-fast", "claude-opus-4-8-thinking-high"],
            "Claude Opus 5": ["Claude Opus 5 Thinking High (Auto Balance)"],
            "Claude Opus 5.5": ["claude-opus-5-5-high", "claude-opus-5-5-max-fast"],
            "Claude Opus 5.6": ["claude-opus-5-6-xhigh", "claude-opus-5-6-high"],
            "Claude Fable 5": ["claude-fable-5-thinking-low", "Claude Fable 5 Thinking High (Auto Intelligence)"],
            "Claude Fable 5.1": ["claude-fable-5-1-thinking-max"],
            "Claude Fable 5.2": ["claude-fable-5-2-medium-fast"],
            "Composer 2.5": ["composer-2.5", "Composer 2.5 Fast (Auto Balance)"],
            "GLM-5.2": ["glm-5.2-high", "glm-5.2-max"],
            "GPT-5.1 Codex Max": ["gpt-5.1-codex-max", "gpt-5.1-codex-max-high"],
            "GPT-5.3 Codex": ["gpt-5.3-codex-high", "gpt-5.3-codex-high-fast"],
            "GPT-5.4 Mini": ["Gpt 5.4 Mini None (Auto Balance)"],
            "GPT-5.5": ["gpt-5.5-high-fast", "gpt-5.5-extra-high", "gpt-5.5-extra-high-fast"],
            "GPT-6.3 Astra": ["gpt-6.3-astra-high", "gpt-6.3-astra-low"],
            "GPT-6.3 Astra Mini": ["gpt-6.3-astra-mini-high"],
            "Gemini 4 Neon": ["gemini-4-neon-xhigh", "gemini-4-neon-high"],
            "Gemini 3.8 Flash": ["gemini-3-8-flash"]
        ]
        for (family, ids) in cases {
            for id in ids { XCTAssertEqual(CursorModelFamily.name(for: id), family, id) }
        }
        for id in ["custom-high", "custom-max", "exp-k1-baklava-p440-bugbot", "grok-bot-default",
                   "accounts/fireworks/models/kimi-k2p5", "Auto", "Vega Xhigh (Auto Balance)", "github_bugbot"] {
            XCTAssertEqual(CursorModelFamily.name(for: id), id)
        }
    }

    func testFamilyIsRankedBeforeTheTopFiveCutoffForBothFigures() throws {
        let start = Date(timeIntervalSince1970: 1_798_761_600)
        var events = CursorUsageEvents()
        let ids = ["grok-5-beta-high", "grok-5-beta-max", "a", "b", "c", "d", "e"]
        let page: [[String: Any]] = ids.map { id in
            let count = id.hasPrefix("grok-") ? 60 : 100
            return ["model": id, "kind": "USAGE_EVENT_KIND_USAGE_BASED", "timestamp": 1_798_761_600_000,
                    "chargedCents": count, "tokenUsage": ["inputTokens": count]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["totalUsageEventsCount": ids.count, "usageEventsDisplay": page])
        _ = try XCTUnwrap(events.add(page: data, of: start, calendar: .utc))
        let history = UsageHistory(calendar: .utc, asOf: start, days: [start: events.day])
        let detail = UsageBreakdown(.today, in: history)
        XCTAssertEqual(detail.totals[.tokens], 620)
        XCTAssertEqual(try XCTUnwrap(detail.totals[.spend]), 6.2, accuracy: 1e-10)
        for figure in [ModelFigure.cost, .tokens] {
            let ranked = detail.models(by: figure)
            XCTAssertEqual(ranked.map(\.name), ["Grok 5", "a", "b", "c", "d", "Other"])
            XCTAssertEqual(ranked.first?.tokens, 120)
            XCTAssertEqual(ranked.first?.dollars, 1.2)
            XCTAssertEqual(ranked.last?.tokens, 100)
            XCTAssertEqual(ranked.last?.dollars, 1)
        }
    }
}
