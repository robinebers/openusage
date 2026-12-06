import Foundation

extension AccountProviderRuntime {
    func cursorUsage(_ usage: [String: Any], client: CursorUsageClient, accessToken: String) async throws -> ProviderUsage {
        let historySource = CursorHistorySource(client: client, accessToken: accessToken, accountID: account.cardID)
        async let history = refreshHistory(using: historySource)
        func rpc(_ label: String, _ url: URL) async -> [String: Any]? {
            await optionalJSON(label) { try await client.connectPost(url, accessToken: accessToken) }
        }
        func page(_ label: String, _ url: URL) async -> [String: Any]? {
            await optionalJSON(label) { try await client.sessionGet(url, accessToken: accessToken) }
        }
        func requestUsage() async -> [String: Any]? {
            await optionalJSON("request-based usage") { try await client.requestBasedUsage(accessToken: accessToken) }
        }
        var summary: [String: Any]?
        var summaryWasRead = false
        func readSummary() async -> [String: Any]? {
            if !summaryWasRead {
                summaryWasRead = true
                summary = await page("usage-summary", CursorUsageClient.usageSummaryURL)
            }
            return summary
        }

        if planRead.isDue(at: now()) {
            let plan = await rpc("plan", CursorUsageClient.planURL)
            let fresh = plan
                .flatMap { ($0["planInfo"] as? [String: Any])?["planName"] as? String }
                .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
            planRead.record(fresh, at: now())
            cursorMergedRead.record(plan.map { $0["isMerged"] as? Bool == true }, at: now())
        }
        if cursorMembershipRead.isDue(at: now()) {
            cursorMembershipRead.record(CursorUsageMapper.membershipType(in: await readSummary()), at: now())
        }
        let planName = planRead.value
        let isMerged = cursorMergedRead.value == true
        let membership = cursorMembershipRead.value
        let isOrgSeat = membership.map(CursorUsageMapper.orgMembershipTypes.contains) ?? false
        let displayPlanName = CursorUsageMapper.resolvedPlanName(planInfoName: planName, membershipType: membership)
        let facts = CursorPlanUsageFacts(usage: usage)

        var mapped: ProviderUsage
        if let unavailable = CursorUsageMapper.requestFallbackMessage(facts: facts, planName: isOrgSeat ? membership : planName) {
            mapped = try CursorUsageSummaryMapper.map(
                summary: await readSummary(), requestUsage: await requestUsage(),
                planName: displayPlanName, unavailableMessage: unavailable
            )
        } else if facts.shouldTryGenericRequestFallback, let requestUsage = await requestUsage(),
                  let requestBased = try? CursorUsageSummaryMapper.map(summary: nil, requestUsage: requestUsage, planName: displayPlanName) {
            mapped = requestBased
        } else {
            var planMembership = membership
            if isMerged {
                mapped = try CursorUsageMapper.mapUsage(
                    usage: usage,
                    planName: planName,
                    creditGrants: nil,
                    stripeBalanceCents: 0,
                    unified: CursorUnifiedBilling(
                        creditBalance: await rpc("credit balance", CursorUsageClient.complatCreditBalanceURL),
                        usageStatus: await page("usage status", CursorUsageClient.usageStatusURL)
                    )
                )
            } else {
                let stripe = await page("prepaid-balance", CursorUsageClient.stripeURL)
                mapped = try CursorUsageMapper.mapUsage(
                    usage: usage,
                    planName: planName,
                    creditGrants: await rpc("credit-grants", CursorUsageClient.creditsURL),
                    stripeBalanceCents: CursorUsageMapper.stripeBalanceCents(from: stripe)
                )
                let needsOnDemand = !mapped.lines.contains { $0.label == "On-demand" }
                if isOrgSeat ? needsOnDemand : facts.isTeamByShape,
                   let summary = await readSummary(),
                   CursorUsageSummaryMapper.hasUsableSummaryPayload(summary) {
                    CursorUsageSummaryMapper.appendMissingOnDemand(from: summary, to: &mapped.lines)
                    planMembership = CursorUsageMapper.membershipType(in: summary) ?? membership
                }
            }
            mapped.plan = CursorUsageMapper.resolvedPlanLabel(planInfoName: planName, membershipType: planMembership)
        }

        if !isMerged, let grokBot = await rpc("Grok Bot usage", CursorUsageClient.grokBotUsageURL),
           let line = CursorUsageMapper.mapGrokBotUsage(grokBot) {
            mapped.lines.append(line)
        }
        mapped.history = await history
        return mapped
    }

    private func optionalJSON(_ label: String, _ request: () async throws -> HTTPResponse?) async -> [String: Any]? {
        let tag = LogTag.plugin("cursor")
        let response: HTTPResponse?
        do {
            response = try await request()
        } catch {
            AppLog.warn(tag, "\(account.cardID) optional \(label) request failed: \(error.logDescription)")
            return nil
        }
        guard let response else {
            AppLog.warn(tag, "\(account.cardID) optional \(label) request could not be prepared from the current session")
            return nil
        }
        guard (200..<300).contains(response.statusCode) else {
            AppLog.warn(tag, "\(account.cardID) optional \(label) request returned HTTP \(response.statusCode)")
            return nil
        }
        guard let body = ProviderParse.jsonObject(response.body) else {
            AppLog.warn(tag, "\(account.cardID) optional \(label) response was not a JSON object")
            return nil
        }
        return body
    }
}
