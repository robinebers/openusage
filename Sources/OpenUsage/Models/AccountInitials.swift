import Foundation

enum AccountInitials {
    /// Keep familiar initials wherever they're unique. For two emails starting with the same
    /// letter, add the domain initial. The last resort is a number in account creation order,
    /// so dragging cards never swaps the badges.
    static func badges(for providers: [Provider]) -> [String: String] {
        var badges: [String: String] = [:]
        for siblings in Dictionary(grouping: providers, by: \.kind).values where siblings.count > 1 {
            var used = Set<String>()
            func assignUnique(_ candidate: (String) -> String) {
                let pending = siblings.filter { badges[$0.id] == nil }
                for (text, matches) in Dictionary(grouping: pending, by: { candidate($0.accountName) }) {
                    guard matches.count == 1, !text.isEmpty, used.insert(text).inserted else { continue }
                    badges[matches[0].id] = text
                }
            }
            assignUnique(tag(for:))
            assignUnique { name in
                let compact = name.filter { !$0.isWhitespace }
                let parts = compact.split(separator: "@")
                if parts.count == 2 { return (parts[0].prefix(1) + parts[1].prefix(1)).uppercased() }
                return compact.prefix(2).uppercased()
            }
            var number = 0
            for account in siblings where badges[account.id] == nil {
                repeat { number += 1 } while used.contains(String(number))
                badges[account.id] = String(number)
            }
        }
        return badges
    }

    static func tag(for name: String) -> String {
        let initials = name.split(whereSeparator: \.isWhitespace).compactMap(\.first)
        guard let first = initials.first else { return "" }
        let letters = initials.count > 1 ? [first, initials[initials.count - 1]] : [first]
        return String(letters).uppercased()
    }
}
