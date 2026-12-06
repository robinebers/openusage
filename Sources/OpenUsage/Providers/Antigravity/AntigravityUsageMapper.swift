import Foundation

struct AntigravityMetric {
    enum Window: String {
        case session = "5h"
        case weekly

        var periodMs: Int { self == .session ? MetricPeriod.sessionMs : MetricPeriod.weekMs }
    }

    let id: String
    let window: Window
    let label: String
    let key: String
    let title: LocalizedStringResource
    let exportKey: String

    static let all = [
        Self(id: "gemini-5h", window: .session, label: "Session", key: "geminiPro",
             title: "Gemini 5h", exportKey: "geminiSession"),
        Self(id: "gemini-weekly", window: .weekly, label: "Weekly", key: "geminiWeekly",
             title: "Gemini Weekly", exportKey: "geminiWeekly"),
        Self(id: "gemini-argon-wtu-weekly", window: .weekly, label: "Argon Weekly", key: "argonWeekly",
             title: "Argon Weekly", exportKey: "argonWeekly"),
        Self(id: "3p-5h", window: .session, label: "Claude", key: "claude",
             title: "Claude/GPT 5h", exportKey: "nonGeminiSession"),
        Self(id: "3p-weekly", window: .weekly, label: "Claude Weekly", key: "claudeWeekly",
             title: "Claude/GPT Weekly", exportKey: "nonGeminiWeekly")
    ]
}

enum AntigravityUsageMapper {
    static func map(_ data: Data) throws -> ProviderUsage {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let response = try? decoder.decode(Response.self, from: data),
              response.status == "SUCCESS", response.command.name == "usage" else {
            throw ProviderError.invalidResponse
        }
        let buckets = response.command.data.groups.flatMap(\.buckets).compactMap(\.quota)
        let lines = try AntigravityMetric.all.compactMap { metric -> MetricLine? in
            let matches = buckets.filter { $0.id == metric.id }
            guard let bucket = matches.first else { return nil }
            guard matches.count == 1, bucket.window == metric.window.rawValue,
                  (0...1).contains(bucket.remainingFraction) else {
                throw ProviderError.invalidResponse
            }
            var reset: Date?
            if let time = bucket.resetTime {
                guard let date = resetDate(time) else { throw ProviderError.invalidResponse }
                // agy reports the Unix epoch for an unused window.
                if date.timeIntervalSince1970 > 0 { reset = date }
            }
            return .percent(metric.label, 100 - bucket.remainingFraction * 100, resetsAt: reset,
                            periodMs: metric.window.periodMs)
        }
        guard !lines.isEmpty else { throw ProviderError.invalidResponse }
        return ProviderUsage(lines: lines)
    }

    private static func resetDate(_ text: String) -> Date? {
        guard let match = text.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?(?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])/),
              DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3))
                .isValidDate(in: Calendar(identifier: .gregorian)) else { return nil }
        return OpenUsageISO8601.date(from: text)
    }

    private struct Response: Decodable {
        let status: String
        let command: Command

        struct Command: Decodable {
            let name: String
            let data: Usage
        }

        struct Usage: Decodable {
            let groups: [Group]
        }

        struct Group: Decodable {
            let buckets: [Bucket]
        }

        struct Bucket: Decodable {
            let quota: Quota?

            private enum Key: CodingKey { case id, disabled }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: Key.self)
                let id = try fields.decode(String.self, forKey: .id)
                guard AntigravityMetric.all.contains(where: { $0.id == id }),
                      try fields.decodeIfPresent(Bool.self, forKey: .disabled) != true else {
                    quota = nil
                    return
                }
                quota = try Quota(from: decoder)
            }
        }

        struct Quota: Decodable {
            let id: String
            let window: String
            let remainingFraction: Double
            let resetTime: String?
        }
    }
}
