import Foundation

/// The command line's JSON: each of `providers` with a reading in `snapshots`, and what its metrics export.
struct LimitsEnvelope: Encodable {
    private let schema = "openusage.limits.v2"
    private let generatedAt: String
    private var providers: [String: WireProvider] = [:]

    init(providers: [Provider], snapshots: [String: ProviderSnapshot], generatedAt: Date = Date()) {
        self.generatedAt = OpenUsageISO8601.string(from: generatedAt)
        for provider in providers {
            guard let snapshot = snapshots[provider.id] else { continue }
            self.providers[provider.id] = WireProvider(provider: provider, snapshot: snapshot, generatedAt: generatedAt)
        }
    }

    var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data(#"{"providers":{},"schema":"\#(schema)"}"#.utf8)
    }

    private struct WireProvider: Encodable {
        let displayName: String
        let plan: String?
        let fetchedAt: String
        let expiresAt: String
        let stale: Bool
        let resources: [String: WireResource]

        init(provider: Provider, snapshot: ProviderSnapshot, generatedAt: Date) {
            displayName = provider.storedFullName
            plan = snapshot.plan
            fetchedAt = OpenUsageISO8601.string(from: snapshot.refreshedAt)
            expiresAt = OpenUsageISO8601.string(from: snapshot.staleAt)
            stale = snapshot.isStale(at: generatedAt)

            var resources: [String: WireResource] = [:]
            for descriptor in provider.widgetDescriptors {
                guard let resource = descriptor.limitResource, let line = snapshot.line(label: descriptor.metricLabel),
                      let value = WireResource(resource: resource, line: line) else { continue }
                resources[resource.key] = value
            }
            self.resources = resources
        }
    }

    private struct WireResource: Encodable {
        let kind: LimitResourceDescriptor.Kind
        var unit: String
        var used: Double?
        var available: Double?
        var limit: Double?
        var remaining: Double?
        var utilization: Double?
        var resetsAt: String?
        var windowSeconds: Double?
        var expiresAt: [String]?

        init?(resource: LimitResourceDescriptor, line: MetricLine) {
            kind = resource.kind
            unit = Self.progressUnit(line) ?? resource.unit

            switch (resource.source, line) {
            case (.progress, .progress(_, let rawUsed, let rawLimit, _, let reset, let periodMs)),
                 (.progressOrValue, .progress(_, let rawUsed, let rawLimit, _, let reset, let periodMs)):
                let boundedLimit = max(0, rawLimit)
                let boundedUsed = max(0, rawUsed)
                used = resource.kind == .consumption ? boundedUsed : nil
                limit = boundedLimit
                remaining = max(0, boundedLimit - boundedUsed)
                available = resource.kind == .balance ? boundedLimit - boundedUsed : nil
                utilization = boundedLimit > 0 ? boundedUsed / boundedLimit : nil
                resetsAt = reset.map(OpenUsageISO8601.string(from:))
                windowSeconds = periodMs.map { Double($0) / 1_000 }

            case (.value, .values(_, let values, let expiries)),
                 (.progressOrValue, .values(_, let values, let expiries)):
                guard let metric = resource.value(in: values) else { return nil }
                unit = metric.currencyCode?.lowercased() ?? unit
                if resource.kind == .balance {
                    available = metric.number
                } else {
                    used = metric.number
                }
                expiresAt = expiries.isEmpty ? nil : expiries.sorted().map(OpenUsageISO8601.string(from:))

            default:
                return nil
            }
        }

        private static func progressUnit(_ line: MetricLine) -> String? {
            guard case .progress(_, _, _, let format, _, _) = line else { return nil }
            switch format {
            case .percent:
                return "percent"
            case .dollars:
                return "usd"
            case .currency(let code):
                return code.lowercased()
            case .count(let suffix):
                let unit = suffix.trimmed
                return unit.isEmpty ? nil : unit
            }
        }
    }
}
