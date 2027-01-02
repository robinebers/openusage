import Foundation

/// Group a day's reported models before either Top Models ranking drops its tail.
/// This runs once per distinct ID, even on days with thousands of usage events.
enum CursorModelFamily {
    static func grouped(_ models: [String: UsageTotals]) -> [String: UsageTotals] {
        Dictionary(models.map { (name(for: $0.key), $0.value) }, uniquingKeysWith: { $0.adding($1) })
    }

    static func name(for id: String) -> String {
        // Auto routing can return a display name in place of the usual hyphenated ID.
        let slug = id.lowercased().replacing(/\s\(auto (?:balance|intelligence)\)$/, with: "").replacing(" ", with: "-")
        // Thinking moved from after the effort to before it. Codex Max is a distinct model.
        let settings = /(?:-thinking)?-(?:none|minimal|low|medium|high|extra-high|xhigh|max|thinking)(?:-thinking)?(?:-fast)?$/
        let base = slug.hasSuffix("-codex-max") ? slug : slug.replacing(settings, with: "")

        if let match = base.wholeMatch(of: /claude-([a-z]+)-(\d+(?:[.-]\d+)?)/) {
            return "Claude \(match.1.capitalized) \(match.2.replacing("-", with: "."))"
        }
        if let match = base.wholeMatch(of: /claude-(\d+(?:[.-]\d+)?)-([a-z]+)/) {
            return "Claude \(match.2.capitalized) \(match.1.replacing("-", with: "."))"
        }
        guard let match = base.wholeMatch(of: /(grok|gpt|gemini|composer|glm)-(\d+(?:[.-]\d+)?)(?:-([a-z]+(?:-[a-z]+)*))?/) else {
            return id
        }
        let (brand, version, variant) = (match.1, match.2.replacing("-", with: "."), match.3)
        let prefix = brand == "gpt" || brand == "glm" ? "\(brand.uppercased())-" : "\(brand.capitalized) "
        guard let variant, !(brand == "grok" && variant == "beta"), !(brand == "composer" && variant == "fast") else {
            return prefix + version
        }
        return prefix + version + " " + variant.replacing("-", with: " ").capitalized
    }
}
