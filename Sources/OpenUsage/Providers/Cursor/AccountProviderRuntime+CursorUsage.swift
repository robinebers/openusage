import Foundation

extension AccountProviderRuntime {
    func cursorUsage(_ usage: [String: Any], client: CursorUsageClient, accessToken: String) async throws -> ProviderUsage {
        let historySource = CursorHistorySource(client: client, accessToken: accessToken, accountID: account.cardID)
        async let history = refreshHistory(using: historySource)
        var summary: [String: Any]?
        var summaryWasRead = false
        func readSummary() async -> [String: Any]? {
            if !summaryWasRead {
                summaryWasRead = true
                summary = await optionalJSON("usage-summary") { try await client.sessionGet(CursorUsageClient.usageSummaryURL, accessToken: accessToken) }
            }
            return summary
        }

        if planRead.isDue(at: now()) {
            let plan = await optionalJSON("plan") { try await client.connectPost(CursorUsageClient.planURL, accessToken: accessToken) }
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
        let fallback = CursorUsageMapper.shouldUseRequestBasedFallback(facts: facts, planName: isOrgSeat ? membership : planName)

        var mapped: ProviderUsage
        if fallback.shouldFallback {
            mapped = try CursorUsageSummaryMapper.map(
                summary: await readSummary(),
                requestUsage: await optionalJSON("request-based usage") { try await client.requestBasedUsage(accessToken: accessToken) },
                planName: displayPlanName,
                unavailableMessage: fallback.message
            )
        } else if facts.shouldTryGenericRequestFallback,
                  let requestUsage = await optionalJSON("request-based usage", { try await client.requestBasedUsage(accessToken: accessToken) }),
                  let requestBased = try? CursorUsageSummaryMapper.map(
                      summary: nil, requestUsage: requestUsage, planName: displayPlanName
                  ) {
            mapped = requestBased
        } else if isMerged {
            mapped = try CursorUsageMapper.mapUsage(
                usage: usage,
                planName: planName,
                creditGrants: nil,
                stripeBalanceCents: 0,
                unified: CursorUnifiedBilling(
                    creditBalance: await optionalJSON("credit balance") {
                        try await client.connectPost(CursorUsageClient.complatCreditBalanceURL, accessToken: accessToken)
                    },
                    usageStatus: await optionalJSON("usage status") { try await client.sessionGet(CursorUsageClient.usageStatusURL, accessToken: accessToken) }
                )
            )
            mapped.plan = CursorUsageMapper.resolvedPlanLabel(planInfoName: planName, membershipType: membership)
        } else {
            let stripe = await optionalJSON("prepaid-balance") { try await client.sessionGet(CursorUsageClient.stripeURL, accessToken: accessToken) }
            mapped = try CursorUsageMapper.mapUsage(
                usage: usage,
                planName: planName,
                creditGrants: await optionalJSON("credit-grants") { try await client.connectPost(CursorUsageClient.creditsURL, accessToken: accessToken) },
                stripeBalanceCents: CursorUsageMapper.stripeBalanceCents(from: stripe)
            )
            mapped.plan = CursorUsageMapper.resolvedPlanLabel(planInfoName: planName, membershipType: membership)
            let needsOnDemand = !mapped.lines.contains { $0.label == "On-demand" }
            if isOrgSeat ? needsOnDemand : facts.isTeamByShape,
               let summary = await readSummary(),
               CursorUsageSummaryMapper.hasUsableSummaryPayload(summary) {
                CursorUsageSummaryMapper.appendMissingOnDemand(from: summary, to: &mapped.lines)
                mapped.plan = CursorUsageMapper.resolvedPlanLabel(
                    planInfoName: planName,
                    membershipType: CursorUsageMapper.membershipType(in: summary) ?? membership
                ) ?? mapped.plan
            }
        }

        if !isMerged, let grokBot = await optionalJSON("Grok Bot usage", { try await client.connectPost(CursorUsageClient.grokBotUsageURL, accessToken: accessToken) }),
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
