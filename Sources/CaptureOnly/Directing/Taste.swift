import Foundation

/// What you like, learned from your notes. Claude gets it with every next question, until you press Forget.
@MainActor
struct Taste {
    static let most = 12
    private(set) var rules: [String]
    private let key: String
    private let defaults: UserDefaults

    init(_ key: String, in defaults: UserDefaults) {
        self.key = key
        self.defaults = defaults
        rules = (defaults.stringArray(forKey: key) ?? []).prefix(Self.most).map { CutCheck.plain($0, limit: 140) }
    }

    /// Keeps a rule that isn't there yet. With too many, the oldest goes.
    mutating func learn(_ rule: String) {
        let rule = CutCheck.plain(rule, limit: 140)
        guard !rule.isEmpty, !rules.contains(where: { $0.caseInsensitiveCompare(rule) == .orderedSame }) else { return }
        rules = Array((rules + [rule]).suffix(Self.most))
        defaults.set(rules, forKey: key)
    }

    mutating func forget(_ rule: String) {
        rules.removeAll { $0 == rule }
        defaults.set(rules, forKey: key)
    }
}
