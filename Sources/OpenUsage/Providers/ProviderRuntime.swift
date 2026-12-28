import Foundation

@MainActor
protocol ProviderRuntime: AnyObject {
    var provider: Provider { get }
    var widgetDescriptors: [WidgetDescriptor] { get }

    func refresh() async -> Result<ProviderSnapshot, RefreshFailure>
    func forgetHourlyReads()
    func restore(_ snapshot: ProviderSnapshot)
    func refreshHourlyReads(of snapshot: ProviderSnapshot) async -> ProviderSnapshot?
    /// Nil for an account whose provider has no resets to claim.
    func resetClaimService(
        expiries: [Date], refreshAccount: @escaping @MainActor () async -> WidgetDataStore.RefreshOutcome
    ) -> ResetClaimService?
}

extension ProviderRuntime {
    var widgetDescriptors: [WidgetDescriptor] { provider.widgetDescriptors }
    func forgetHourlyReads() {}
    func restore(_ snapshot: ProviderSnapshot) {}
    func refreshHourlyReads(of snapshot: ProviderSnapshot) async -> ProviderSnapshot? { nil }
    func resetClaimService(
        expiries: [Date], refreshAccount: @escaping @MainActor () async -> WidgetDataStore.RefreshOutcome
    ) -> ResetClaimService? { nil }
}

struct ProviderUsage: Equatable, Sendable {
    var plan: String?
    var lines: [MetricLine]
    /// Kept in English, as a provider's own notice is, and shown in the app's language when the catalog has it.
    var notice: String?
    var history: UsageHistory?
    /// Row titles this reading renames, keyed by line label. Each title is kept in English and shown in the app's language.
    var lineTitles: [String: String] = [:]
    /// Labels of lines the provider keeps serving past from another pool. See `WidgetData.drawsOnReserve`.
    var reserveBackedLines: Set<String> = []
}

extension MetricLine {
    static func percent(_ label: String, _ used: Double, resetsAt: Date? = nil, periodMs: Int? = nil) -> MetricLine {
        .progress(label: label, used: used, limit: 100, format: .percent, resetsAt: resetsAt, periodDurationMs: periodMs)
    }
}

func loadOffMainActor<T: Sendable>(_ load: @escaping @Sendable () throws -> T) async throws -> T {
    try await Task.detached(priority: .utility, operation: load).value
}
