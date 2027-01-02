import Foundation

extension AccountProviderRuntime {
    func cursorUsage(_ usage: [String: Any], client: CursorUsageClient) async throws -> ProviderUsage {
        func rpc(_ label: String, _ url: URL) async -> [String: Any]? {
            await optionalJSON(label) { try await client.connectPost(url) }
        }
        func page(_ label: String, _ url: URL) async -> [String: Any]? {
            await optionalJSON(label) { try await client.sessionGet(url) }
        }
        func requestUsage() async -> [String: Any]? {
            await optionalJSON("request-based usage") { try await client.requestBasedUsage() }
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
            planRead.record(plan.flatMap { ProviderParse.text(($0["planInfo"] as? [String: Any])?["planName"]) }, at: now())
            if let plan { cursorPlansMerged = plan["isMerged"] as? Bool == true }
        }
        if cursorMembershipRead.isDue(at: now()) {
            cursorMembershipRead.record(CursorUsageMapper.membershipType(in: await readSummary()), at: now())
        }
        let planName = planRead.value
        let isMerged = cursorPlansMerged
        async let history = cursorHistory(client, merged: isMerged)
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
                mapped = try CursorUsageMapper.mapUsage(facts, planName: planName, billing: .unified(
                    creditBalance: await rpc("credit balance", CursorUsageClient.complatCreditBalanceURL),
                    usageStatus: await page("usage status", CursorUsageClient.usageStatusURL)
                ))
                if let modelCredits = await modelCredits(client) { mapped.lines.append(modelCredits) }
            } else {
                let stripe = await page("prepaid-balance", CursorUsageClient.stripeURL)
                mapped = try CursorUsageMapper.mapUsage(facts, planName: planName, billing: .separate(
                    creditGrants: await rpc("credit-grants", CursorUsageClient.creditsURL),
                    stripeBalanceCents: CursorUsageMapper.stripeBalanceCents(from: stripe)
                ))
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
        let reading = await history
        if isMerged, let reading, reading.days[reading.calendar.startOfDay(for: reading.asOf)] == nil {
            // The unified report reads all due dates together, including today. On failure,
            // neither a default zero nor the sum of older cached days is a current reading.
            for descriptor in widgetDescriptors where descriptor.historyRow != nil {
                mapped.lines.append(.badge(label: descriptor.metricLabel, text: WidgetData.noDataDetail))
            }
        } else {
            mapped.history = reading
        }
        return mapped
    }

    private func cursorHistory(_ client: CursorUsageClient, merged: Bool) async -> UsageHistory? {
        if merged {
            return await refreshHistory(using: CursorDailyUsage(client: client, accountID: account.cardID), ledger: cursorUnifiedLedger)
        }
        return await refreshHistory(using: CursorHistorySource(client: client, accountID: account.cardID))
    }

    /// The visible grants are read only without dollars, and hourly while they hold no Model Credits either.
    private func modelCredits(_ client: CursorUsageClient) async -> MetricLine? {
        let active = await optionalJSON("active grants") { try await client.connectPost(CursorUsageClient.activeGrantsURL) }
        if let line = CursorModelCredits.line(activeGrants: active, now: now()) {
            cursorModelCreditsRead.forget()
            return line
        }
        guard cursorModelCreditsRead.value == true || cursorModelCreditsRead.isDue(at: now()) else { return nil }
        guard let visible = await optionalJSON("visible grants", { try await client.visibleGrants() }) else { return nil }
        let line = CursorModelCredits.line(visibleGrants: visible, now: now())
        cursorModelCreditsRead.record(line != nil, at: now())
        return line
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
        guard response.isSuccess else {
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
