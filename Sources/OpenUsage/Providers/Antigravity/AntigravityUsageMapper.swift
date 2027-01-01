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
             title: "Other 5h", exportKey: "nonGeminiSession"),
        Self(id: "3p-weekly", window: .weekly, label: "Claude Weekly", key: "claudeWeekly",
             title: "Other Weekly", exportKey: "nonGeminiWeekly")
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
        let reported = response.command.data.groups.flatMap(\.buckets).compactMap(\.line)
        let lines = AntigravityMetric.all.compactMap { metric in reported.first { $0.label == metric.label } }
        guard !lines.isEmpty, lines.count == reported.count else { throw ProviderError.invalidResponse }
        return ProviderUsage(lines: lines)
    }

    private struct Response: Decodable {
        let status: String
        let command: Command

        struct Command: Decodable {
            let name: String
            let data: Usage
        }

        struct Usage: Decodable { let groups: [Group] }
        struct Group: Decodable { let buckets: [Bucket] }
    }

    private struct Bucket: Decodable {
        let line: MetricLine?

        private enum Key: CodingKey { case id, disabled, window, remainingFraction, resetTime }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            let id = try fields.decode(String.self, forKey: .id)
            guard let metric = AntigravityMetric.all.first(where: { $0.id == id }),
                  try fields.decodeIfPresent(Bool.self, forKey: .disabled) != true else {
                line = nil
                return
            }
            let remaining = try fields.decode(Double.self, forKey: .remainingFraction)
            // After a reset, agy can report slightly over 100% remaining (observed 1.0008984).
            guard (0...1.001).contains(remaining),
                  try fields.decode(String.self, forKey: .window) == metric.window.rawValue else {
                throw ProviderError.invalidResponse
            }
            let reset = try fields.decodeIfPresent(String.self, forKey: .resetTime).flatMap(Self.resetDate)
            line = .percent(metric.label, 100 - min(remaining, 1) * 100, resetsAt: reset, periodMs: metric.window.periodMs)
        }

        private static func resetDate(_ text: String) throws -> Date? {
            let timestamp = #/
                ([0-9]{4})-([0-9]{2})-([0-9]{2})T
                (?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?
                (?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])
                /#
            guard let match = text.wholeMatch(of: timestamp),
                  DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3))
                    .isValidDate(in: Calendar(identifier: .gregorian)),
                  let date = OpenUsageISO8601.date(from: text) else { throw ProviderError.invalidResponse }
            // agy reports the Unix epoch for an unused window.
            return date.timeIntervalSince1970 > 0 ? date : nil
        }
    }
}
