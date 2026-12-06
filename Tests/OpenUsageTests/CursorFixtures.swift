import XCTest
@testable import OpenUsage

enum CursorFixtures {
    /// A JWT whose subject carries the user id the cursor.com cookie endpoints need.
    static let accessToken = "e30." + Data(#"{"sub":"auth0|user_fake"}"#.utf8).base64EncodedString()
        .replacingOccurrences(of: "=", with: "") + ".sig"

    /// `GetCurrentPeriodUsage` for a personal seat a quarter through its plan, $120 into a $500 on-demand cap.
    static let individualUsage = #"""
    {"autoBucketModels":["fake-model"],"autoModelSelectedDisplayMessage":"fake","billingCycleEnd":"1764547200000",
     "billingCycleStart":"1761955200000","displayMessage":"fake","displayThreshold":50,"enabled":true,
     "namedModelSelectedDisplayMessage":"fake",
     "planUsage":{"apiPercentUsed":40,"autoPercentUsed":20,"bonusTooltip":"fake","limit":40000,"remaining":30000,
                  "remainingBonus":false,"totalPercentUsed":25},
     "spendLimitUsage":{"individualLimit":50000,"individualRemaining":38000,"limitType":"user"}}
    """#
}

extension XCTestCase {
    /// Refreshes a Cursor account whose endpoints answer with `routes`, matched by path, and with a 404
    /// for any other. Returns the plan, each row that has data by its title, and the paths requested.
    @MainActor
    func refreshCursor(
        accessToken: String = CursorFixtures.accessToken, routes: [URL: String?]
    ) async throws -> (plan: String?, data: [String: WidgetData], paths: [String]) {
        let account = Account(kind: .cursor, label: "Cursor")
        let vault = InMemoryCredentialVault()
        try vault.save(.oauth(OAuthTokens(accessToken: accessToken, refreshToken: "refresh")), for: account.id)
        let bodies = Dictionary(uniqueKeysWithValues: routes.compactMap { url, body in body.map { (url.path, $0) } })
        let http = RoutingHTTPClient { request in
            bodies[request.url.path].map { .json($0) } ?? .json("", status: 404)
        }
        let runtime = AccountProviderRuntime(account: account, vault: vault, http: http)
        let store = WidgetDataStore.forTesting([runtime], defaults: isolatedDefaults())
        _ = await store.refresh(providerID: runtime.provider.id, force: true)
        XCTAssertNil(store.errorMessage(for: runtime.provider.id))
        var data: [String: WidgetData] = [:]
        for descriptor in runtime.widgetDescriptors {
            let widget = store.data(for: descriptor)
            if widget.hasData { data[widget.title] = widget }
        }
        return (store.plan(for: runtime.provider.id), data, http.requests.map(\.url.path))
    }
}
