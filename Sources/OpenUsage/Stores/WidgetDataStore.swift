import Foundation
import Observation

@MainActor
@Observable
final class WidgetDataStore {
    @ObservationIgnored private var registry: WidgetRegistry
    /// Every account's runtime. The container swaps them in place on an account change.
    @ObservationIgnored private(set) var providersByID: [String: ProviderRuntime]
    private let cache: ProviderSnapshotCache
    private let defaults: UserDefaults
    private let now: () -> Date
    private let providerRefreshTimeout: TimeInterval
    private let offlineRetryDelays: [TimeInterval]

    private static let meterStyleKey = "meterStyle"
    private static let resetDisplayModeKey = "resetDisplayMode"
    private static let priorityWarningKey = "priorityWarning"
    private static let priorityCriticalKey = "priorityCritical"
    private static let priorityBurningFastKey = "priorityBurningFast"
    private static let priorityUseItOrLoseItKey = "priorityUseItOrLoseIt"
    private static let paceMarksKey = "paceMarks"
    private static let slowProviderRefreshThreshold: TimeInterval = 10
    static let defaultProviderRefreshTimeout: TimeInterval = 120

    var snapshots: [String: ProviderSnapshot] = [:] {
        didSet { latchBurningFast() }
    }
    private var inFlight: [String: Task<RefreshOutcome, Never>] = [:]
    var refreshingProviderIDs: Set<String> { Set(inFlight.keys) }
    var lastRefreshAt: Date?

    private(set) var backoffs: [String: RefreshBackoff] = [:]

    var meterStyle: WidgetDisplayMode {
        didSet { defaults.set(meterStyle.rawValue, forKey: Self.meterStyleKey) }
    }

    var resetDisplayMode: ResetDisplayMode {
        didSet { defaults.set(resetDisplayMode.rawValue, forKey: Self.resetDisplayModeKey) }
    }

    var priorityLimits: PriorityLimits {
        didSet {
            defaults.set(priorityLimits.warning, forKey: Self.priorityWarningKey)
            defaults.set(priorityLimits.critical, forKey: Self.priorityCriticalKey)
        }
    }

    /// Priority lists limits that would run out before they reset, however much they have left.
    var showsBurningFast: Bool {
        didSet { defaults.set(showsBurningFast, forKey: Self.priorityBurningFastKey) }
    }

    /// Priority lists limits with over half left that reset within a day, the same rule as the Use It or Lose It alert.
    var showsUseItOrLoseIt: Bool {
        didSet { defaults.set(showsUseItOrLoseIt, forKey: Self.priorityUseItOrLoseItKey) }
    }

    /// Bars and Priority's rings mark where usage would be at an even pace through the window.
    var showsPaceMarks: Bool {
        didSet { defaults.set(showsPaceMarks, forKey: Self.paceMarksKey) }
    }

    /// The limits that were burning fast at their last reading, with their window's reset. See `BurningFast`.
    private(set) var burningFastWindows: [String: Date] = [:]

    /// What Priority lists as burning fast, or nil while the setting is off.
    var burningFast: BurningFast? {
        showsBurningFast ? BurningFast(latched: burningFastWindows) : nil
    }

    init(
        registry: WidgetRegistry,
        providers: [ProviderRuntime],
        defaults: UserDefaults,
        now: @escaping () -> Date = Date.init,
        providerRefreshTimeout: TimeInterval = WidgetDataStore.defaultProviderRefreshTimeout,
        offlineRetryDelays: [TimeInterval] = RefreshSetting.offlineRetryDelays,
    ) {
        precondition(providerRefreshTimeout > 0)
        self.registry = registry
        self.providersByID = Dictionary(uniqueKeysWithValues: providers.map { ($0.provider.id, $0) })
        self.cache = ProviderSnapshotCache(userDefaults: defaults)
        self.defaults = defaults
        self.now = now
        self.providerRefreshTimeout = providerRefreshTimeout
        self.offlineRetryDelays = offlineRetryDelays
        self.meterStyle = defaults.enumValue(forKey: Self.meterStyleKey, default: .remaining)
        self.resetDisplayMode = defaults.enumValue(forKey: Self.resetDisplayModeKey, default: .relative)
        self.priorityLimits = PriorityLimits(
            warning: defaults.object(forKey: Self.priorityWarningKey) as? Int ?? PriorityLimits.standard.warning,
            critical: defaults.object(forKey: Self.priorityCriticalKey) as? Int ?? PriorityLimits.standard.critical
        )
        self.showsBurningFast = defaults.bool(forKey: Self.priorityBurningFastKey, default: true)
        self.showsUseItOrLoseIt = defaults.bool(forKey: Self.priorityUseItOrLoseItKey, default: true)
        self.showsPaceMarks = defaults.bool(forKey: Self.paceMarksKey, default: false)
        self.snapshots = cache.load(for: registry.providers)
        for (id, snapshot) in snapshots { providersByID[id]?.restore(snapshot) }
    }

    func apply(providers: [ProviderRuntime], registry: WidgetRegistry) {
        self.registry = registry
        let previous = providersByID
        providersByID = Dictionary(uniqueKeysWithValues: providers.map { ($0.provider.id, $0) })
        let ids = Set(providersByID.keys)
        for (id, task) in inFlight where providersByID[id] !== previous[id] || providersByID[id]?.provider.isEnabled == false {
            task.cancel()
        }
        inFlight = inFlight.filter { providersByID[$0.key] === previous[$0.key] }
        let next = snapshots.filter { ids.contains($0.key) }
        let removed = next.count < snapshots.count
        snapshots = next
        if removed { cache.save(next) }
        backoffs = backoffs.filter { ids.contains($0.key) }
    }

    func refreshAll(force: Bool = false) async {
        await refreshPass(registry.providers.map(\.id), force: force)
    }

    private func refreshPass(_ providerIDs: [String], force: Bool) async {
        let start = ProcessInfo.processInfo.systemUptime
        AppLog.notice(.refresh, "batch start (\(providerIDs.count) providers, force=\(force))")
        let outcomes = await refresh(providerIDs: providerIDs, force: force)
        lastRefreshAt = now()
        let durationMs = durationMilliseconds(since: start)
        let refreshed = outcomes.count { $0 == .refreshed }
        let failed = outcomes.count { $0 == .failed }
        let cached = outcomes.count { $0 == .cacheHit }
        let backedOff = outcomes.count { $0 == .backedOff }
        AppLog.notice(.refresh, "batch end (\(durationMs)ms, \(refreshed) ok / \(failed) failed / \(cached) cached / \(backedOff) backed off)")
    }

    @discardableResult
    func refresh(providerIDs: [String], force: Bool, forCLI: Bool = false) async -> [RefreshOutcome] {
        let tasks = providerIDs.map { providerID in
            Task { await self.refresh(providerID: providerID, force: force, rereadHourly: force, forCLI: forCLI) }
        }
        var outcomes: [RefreshOutcome] = []
        outcomes.reserveCapacity(tasks.count)
        for task in tasks {
            outcomes.append(await task.value)
        }
        return outcomes
    }

    func refreshForCLI(providerID: String?) async throws -> [String: CLIRefreshStatus] {
        let providers = try UsageReader.select(registry.providers, matching: providerID)
        let outcomes = await refresh(providerIDs: providers.map(\.id), force: false, forCLI: true)
        var statuses: [String: CLIRefreshStatus] = [:]
        for (provider, outcome) in zip(providers, outcomes) {
            guard providersByID[provider.id]?.provider.isEnabled == true else { continue }
            statuses[provider.id] = switch outcome {
            case .refreshed: .refreshed
            case .cacheHit: .cacheHit
            case .skipped: backoffs[provider.id]?.holds(at: now(), forced: true) == true ? .rateLimited : .failed
            case .backedOff: backoffs[provider.id]?.providerAsked == true ? .rateLimited : .backedOff
            case .failed: backoffs[provider.id]?.providerAsked == true ? .rateLimited : .failed
            }
        }
        if !defaults.synchronize() { AppLog.error(.cache, "Could not synchronize usage after CLI refresh") }
        return statuses
    }

    enum RefreshOutcome: Sendable { case refreshed, failed, cacheHit, skipped, backedOff }

    @discardableResult
    func refresh(providerID: String, force: Bool = false, rereadHourly: Bool = false, forCLI: Bool = false) async -> RefreshOutcome {
        guard providersByID[providerID]?.provider.isEnabled == true else { return .skipped }
        if forCLI, let running = inFlight[providerID] { return await running.value }
        let freshness = forCLI ? CLIRefreshStatus.freshness : RefreshSetting.interval
        if !force, let shown = snapshots[providerID],
           (0..<freshness).contains(now().timeIntervalSince(shown.refreshedAt)) {
            AppLog.debug(.refresh, "cache hit \(providerID)")
            return .cacheHit
        }
        if !force { AppLog.debug(.refresh, "cache miss \(providerID)") }

        if let backoff = backoffs[providerID], backoff.holds(at: now(), forced: force) {
            AppLog.debug(.refresh, "backoff skip \(providerID) (\(Int(backoff.retryAt.timeIntervalSince(now())))s left)")
            return .backedOff
        }

        while let running = inFlight[providerID] {
            guard force else {
                AppLog.debug(.refresh, "cache skip \(providerID) (already in flight)")
                return .skipped
            }
            _ = await running.value
            if backoffs[providerID]?.holds(at: now(), forced: true) == true { return .backedOff }
        }
        guard let provider = providersByID[providerID], provider.provider.isEnabled else { return .skipped }
        let work = Task {
            defer { if self.providersByID[providerID] === provider { self.inFlight[providerID] = nil } }
            return await self.performRefresh(provider, providerID: providerID, rereadHourly: rereadHourly)
        }
        inFlight[providerID] = work
        return await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private func performRefresh(_ provider: ProviderRuntime, providerID: String, rereadHourly: Bool) async -> RefreshOutcome {
        let start = ProcessInfo.processInfo.systemUptime
        var retries = offlineRetryDelays[...]
        var result: Result<ProviderSnapshot, RefreshFailure>
        while true {
            result = await ProviderRefreshDeadline.run(timeout: providerRefreshTimeout) { () -> Result<ProviderSnapshot, RefreshFailure> in
                guard !Task.isCancelled else { return .failure(RefreshFailure(error: CancellationError())) }
                if rereadHourly { provider.forgetHourlyReads() }
                return await provider.refresh()
            }
                ?? .failure(RefreshFailure("Refresh timed out after \(Int(providerRefreshTimeout))s", kind: .refused))
            guard case .failure(let failure) = result, failure.kind == .offline, let delay = retries.popFirst() else { break }
            AppLog.warn(.refresh, "\(providerID) offline: \(failure.logMessage) Retrying in \(Int(delay.rounded(.up)))s.")
            guard (try? await Task.sleep(for: .seconds(delay))) != nil else { break }
        }
        guard providersByID[providerID] === provider else {
            AppLog.debug(.refresh, "dropped \(providerID) refresh; the account was removed")
            return .skipped
        }
        let enabled = provider.provider.isEnabled
        guard enabled, !Task.isCancelled else {
            if case .failure(let failure) = result, case .rateLimited = failure.kind {
                let outcome = recordFailure(failure, providerID: providerID)
                return enabled ? outcome : .skipped
            }
            AppLog.debug(.refresh, "dropped \(providerID) refresh; \(enabled ? "cancelled" : "account disabled")")
            return .skipped
        }
        let durationMs = durationMilliseconds(since: start)
        if TimeInterval(durationMs) >= Self.slowProviderRefreshThreshold * 1000 {
            AppLog.warn(
                .refresh,
                "\(providerID) slow refresh (\(durationMs)ms, threshold=\(Int(Self.slowProviderRefreshThreshold * 1000))ms)"
            )
        }
        let snapshot: ProviderSnapshot
        switch result {
        case .failure(let failure): return recordFailure(failure, providerID: providerID)
        case .success(let refreshed): snapshot = refreshed
        }
        store(snapshot, for: providerID)
        AppLog.info(.refresh, "\(providerID) ok (\(durationMs)ms)")
        return .refreshed
    }

    func refreshHourlyReads() async {
        for id in registry.providers.map(\.id) {
            guard let provider = providersByID[id], provider.provider.isEnabled, inFlight[id] == nil, let snapshot = snapshots[id],
                  backoffs[id]?.holds(at: now(), forced: false) != true
            else { continue }
            let read = await ProviderRefreshDeadline.run(timeout: providerRefreshTimeout) { () -> ProviderSnapshot? in
                guard provider.provider.isEnabled else { return nil }
                return await provider.refreshHourlyReads(of: snapshot)
            }
            guard let read else {
                AppLog.warn(.refresh, "\(id) hourly reads timed out after \(Int(providerRefreshTimeout))s")
                continue
            }
            guard let updated = read, providersByID[id] === provider, provider.provider.isEnabled, snapshots[id] == snapshot else { continue }
            snapshots[id] = updated
            cache.save(snapshots)
        }
    }

    private func recordFailure(_ failure: RefreshFailure, providerID: String) -> RefreshOutcome {
        let backoff = RefreshBackoff.after(failure, previous: backoffs[providerID], now: now())
        backoffs[providerID] = backoff
        let wait = Int(backoff.retryAt.timeIntervalSince(now()))
        AppLog.warn(.refresh, "\(providerID) failed: \(failure.logMessage) Next try in \(wait)s.")
        return .failed
    }

    private func durationMilliseconds(since start: TimeInterval) -> Int {
        max(0, Int((ProcessInfo.processInfo.systemUptime - start) * 1000))
    }

    /// Installs a validated key's runtime and snapshot together. Reads started by the previous
    /// runtime can finish later, but the runtime identity check discards their results.
    func replaceProvider(_ provider: ProviderRuntime, snapshot: ProviderSnapshot) {
        let id = provider.provider.id
        inFlight.removeValue(forKey: id)?.cancel()
        providersByID[id] = provider
        store(snapshot, for: id)
    }

    private func store(_ snapshot: ProviderSnapshot, for providerID: String) {
        backoffs[providerID] = nil
        snapshots[providerID] = snapshot
        cache.save(snapshots)
    }

    private func latchBurningFast() {
        let at = now()
        let previous = BurningFast(latched: burningFastWindows)
        var burning: [String: Date] = [:]
        for descriptor in registry.providers.flatMap({ registry.descriptors(for: $0.id) }) {
            let data = data(for: descriptor)
            guard let reset = data.resetsAt,
                  BurningFast.isBurning(data, now: at, wasBurning: previous.wasBurning(descriptor.id, data, now: at)) else { continue }
            burning[descriptor.id] = reset
        }
        if burning != burningFastWindows { burningFastWindows = burning }
    }

    func errorMessage(for providerID: String) -> String? {
        backoffs[providerID].flatMap { $0.providerAsked ? nil : $0.message }
    }

    func notice(for providerID: String) -> String? {
        if backoffs[providerID] != nil { return errorMessage(for: providerID) }
        if providersByID[providerID]?.provider.needsAntigravitySignIn == true, snapshots[providerID] == nil, inFlight[providerID] == nil {
            return String(localized: "Sign in again with the Antigravity CLI to read usage.")
        }
        return snapshots[providerID]?.notice?.localized
    }

    func usageBreakdown(for descriptor: WidgetDescriptor) -> UsageBreakdown? {
        snapshots[descriptor.providerID]?.usageBreakdowns?[descriptor.key]
    }

    func data(for descriptor: WidgetDescriptor) -> WidgetData {
        var result: WidgetData
        if let snapshot = snapshots[descriptor.providerID],
           let line = snapshot.line(label: descriptor.metricLabel)
               ?? descriptor.unreportedValues.map({ .values(label: descriptor.metricLabel, values: $0) }) {
            result = resolve(line, descriptor: descriptor)
            result.title = snapshot.lineTitles?[descriptor.metricLabel]?.localized ?? result.title
            result.drawsOnReserve = snapshot.reserveBackedLines?.contains(descriptor.metricLabel) == true
        } else {
            result = descriptor.sample
            result.hasData = false
        }

        result.displayMode = meterStyle
        result.isGrantedBalance = descriptor.providerKind == .capy && descriptor.limitResource?.kind == .balance
        result.priorityLimits = priorityLimits
        result.resetDisplayMode = resetDisplayMode
        result.showsPaceMarks = showsPaceMarks
        return result
    }

    /// The accounts with their lines, in the order the dashboard shows them.
    func accounts(in groups: [ProviderMetrics]) -> [DashboardAccount] {
        families(in: groups).flatMap(\.accounts)
    }

    func families(in groups: [ProviderMetrics], keeping selected: Set<String> = []) -> [DashboardFamily] {
        DashboardFamily.make(groups: groups, keeping: selected, isWaiting: { provider in
            snapshots[provider.id] == nil && problem(for: provider.id) == nil
        }) {
            DashboardLine(descriptor: $0, data: data(for: $0))
        }
    }

    func plan(for providerID: String) -> String? {
        snapshots[providerID]?.plan
    }

    /// Why an account needs the user: Priority lists it under Needs Attention, and its page says why and offers Sign In Again.
    /// Old values count only once a refresh has failed. Until then they are waiting for their next read, as on launch.
    func problem(for providerID: String) -> String? {
        notice(for: providerID) ?? (backoffs[providerID] == nil ? nil : stalenessHint(for: providerID))
    }

    func stalenessHint(for providerID: String) -> String? {
        let date = now()
        let backoff = backoffs[providerID]
        if let backoff, backoff.providerAsked, date < backoff.retryAt {
            let name = providersByID[providerID]?.provider.displayName ?? String(localized: "The provider")
            return String(localized: "\(name) asked OpenUsage to wait. Retrying at \(Formatters.compactClock(backoff.retryAt, now: date)).")
        }
        if let snapshot = snapshots[providerID], snapshot.isStale(at: date),
           let duration = Formatters.duration(from: snapshot.refreshedAt, to: date) {
            return String(localized: "Last updated \(duration) ago")
        }
        return backoff?.providerAsked == true ? String(localized: "Waiting to retry after a rate limit.") : nil
    }

    private func resolve(_ line: MetricLine, descriptor: WidgetDescriptor) -> WidgetData {
        switch line {
        case .progress(_, let used, let limit, let format, let resetsAt, let periodDurationMs):
            let normalizedUsed = format == .percent ? ProviderParse.clampPercent(used) : used
            var result = WidgetData(
                title: descriptor.sample.title,
                kind: format.metricKind,
                currencyCode: format.currencyCode,
                used: normalizedUsed,
                limit: limit,
                resetsAt: resetsAt,
                periodDurationMs: periodDurationMs
            )
            result.startsOnFirstUse = descriptor.sample.startsOnFirstUse
            return result
        case .values(_, let values, let expiriesAt):
            var data = descriptor.sample
            data.values = values
            data.limit = nil
            data.expiriesAt = expiriesAt
            data.hasData = !data.values.isEmpty
            return data
        case .badge(_, let text):
            var data = descriptor.sample
            data.valueTextOverride = data.unboundedValueWord.map { "\(text) \($0)" } ?? text
            return data
        }
    }

}
