import Foundation

struct LimitResourceDescriptor: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable, Encodable {
        case consumption
        case balance
    }

    enum Source: Hashable, Sendable {
        case progress
        case value(kind: MetricKind, label: String? = nil)
        case progressOrValue(kind: MetricKind, label: String? = nil)
    }

    let key: String
    let kind: Kind
    let unit: String
    let source: Source

    init(_ key: String, kind: Kind = .consumption, unit: String, source: Source = .progress) {
        self.key = key
        self.kind = kind
        self.unit = unit
        self.source = source
    }

    /// The figure of a values line this resource reads.
    func value(in values: [MetricValue]) -> MetricValue? {
        switch source {
        case .progress:
            nil
        case .value(let kind, let label), .progressOrValue(let kind, let label):
            values.first { $0.kind == kind && (label == nil || $0.label == label) }
        }
    }
}
