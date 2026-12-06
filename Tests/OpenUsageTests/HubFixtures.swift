import Foundation
import XCTest
@testable import OpenUsage

/// A CLIProxyAPI hub as the tests see one: its address, its logins, and the listing it answers with.
enum HubFixtures {
    static let url = URL(string: "http://mini.local:8317")!

    /// `GET /v0/management/auth-files` as CLIProxyAPI v8.0.47 (90c447d) answered it, with dummy logins and
    /// the per-entry counters, timestamps, and file paths left out.
    static let recordedListing = #"""
    {"files":[
    {"account":"alice@example.com","account_type":"oauth","auth_index":"b799da203df01af5","disabled":false,"email":"alice@example.com","id":"claude-alice@example.com.json","label":"alice@example.com","name":"claude-alice@example.com.json","provider":"claude","status":"active","status_message":"","type":"claude","unavailable":false},
    {"account_type":"oauth","auth_index":"b9e9b8780e7ae25b","disabled":false,"id":"claude-apikey-file.json","label":"claude","name":"claude-apikey-file.json","provider":"claude","status":"active","status_message":"","type":"claude","unavailable":false},
    {"account":"disabled@example.com","account_type":"oauth","auth_index":"c62b935696257364","disabled":true,"email":"disabled@example.com","id":"claude-disabled@example.com.json","label":"disabled@example.com","name":"claude-disabled@example.com.json","provider":"claude","status":"disabled","status_message":"","type":"claude","unavailable":false},
    {"account":"notoken@example.com","account_type":"oauth","auth_index":"4af9debc50b6ca56","disabled":false,"email":"notoken@example.com","id":"claude-notoken@example.com.json","label":"notoken@example.com","name":"claude-notoken@example.com.json","provider":"claude","status":"active","status_message":"","type":"claude","unavailable":false},
    {"account":"codex-user@example.com","account_type":"oauth","auth_index":"2eff6fcd14d4e964","disabled":false,"email":"codex-user@example.com","id":"codex-codex-user@example.com-plus.json","id_token":{"chatgpt_account_id":"acct-dummy-0001","plan_type":"plus"},"label":"codex-user@example.com","name":"codex-codex-user@example.com-plus.json","provider":"codex","status":"active","status_message":"","type":"codex","unavailable":false},
    {"account":"kim@example.com","account_type":"oauth","auth_index":"e1c935aa6b063328","disabled":false,"email":"kim@example.com","id":"kimi-kim@example.com.json","label":"kim@example.com","name":"kimi-kim@example.com.json","provider":"kimi","status":"active","status_message":"","type":"kimi","unavailable":false}
    ]}
    """#

    /// An OAuth login named after its id, at auth index `index-<id>`. A ChatGPT login is signed in to the
    /// workspace `acct-<id>`.
    static func login(
        _ id: String, _ provider: String, index: String? = nil, label: String? = nil, disabled: Bool = false, workspace: String? = nil
    ) -> HubLogin {
        HubLogin(
            id: id, authIndex: index ?? "index-\(id)", provider: provider, label: label ?? id, isOAuth: true, isDisabled: disabled,
            chatGPTAccountID: provider == "codex" ? workspace ?? "acct-\(id)" : nil
        )
    }

    /// The listing a hub answers with for `logins`; `HubLogin.listing(from:)` reads it back as the same logins.
    static func listing(_ logins: [HubLogin]) -> String {
        let files = logins.map { login in
            var file: [String: Any] = [
                "id": login.id, "provider": login.provider, "email": login.label,
                "account_type": login.isOAuth ? "oauth" : "api_key", "disabled": login.isDisabled
            ]
            file["auth_index"] = login.authIndex
            file["id_token"] = login.chatGPTAccountID.map { ["chatgpt_account_id": $0] }
            return file
        }
        return String(decoding: try! JSONSerialization.data(withJSONObject: ["files": files]), as: UTF8.self)
    }
}

extension CLIProxyHubSync {
    convenience init(accounts: AccountStore, http: any HTTPClient, gate: CLIProxyHubGate = CLIProxyHubGate()) {
        self.init(accounts: accounts, client: CLIProxyHubClient(http: http, gate: gate))
    }
}

extension XCTestCase {
    /// An account store with the hub at `HubFixtures.url` connected and `logins` mirrored from it.
    @MainActor
    func makeHubStore(
        defaults: UserDefaults? = nil, vault: any CredentialVault = InMemoryCredentialVault(), key: String = "mgmt-key", logins: [HubLogin] = []
    ) throws -> (store: AccountStore, hub: CLIProxyHub) {
        let store = AccountStore(defaults: defaults ?? isolatedDefaults(), vault: vault, hubKeys: InMemoryHubKeyVault())
        let hub = CLIProxyHub(url: HubFixtures.url)
        try store.addHub(hub, key: key)
        try store.mirror(logins, from: hub.id)
        return (store, hub)
    }
}
