import Foundation

struct CredentialScanner {
    private struct Rule: Decodable {
        struct Examples: Decodable {
            let match: [String]
            let ignore: [String]
        }

        enum Validator: String, Decodable { case luhn }

        let id: String
        let label: String
        let expression: String
        let flags: String
        let groups: [String]
        let validator: Validator?
        let examples: Examples
    }

    private struct Configuration: Decodable {
        struct Regression: Decodable {
            let text: String
            let ids: [String]
        }

        let version: Int
        let mask: String
        let rules: [Rule]
        let regression: [Regression]
    }

    private let config: Configuration
    private let rules: [(rule: Rule, regex: NSRegularExpression)]

    var ruleCount: Int { rules.count }

    init(url: URL) throws {
        let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url))
        guard config.version == 1, !config.rules.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        self.config = config
        rules = try config.rules.map { rule in
            var options: NSRegularExpression.Options = []
            if rule.flags.contains("i") { options.insert(.caseInsensitive) }
            if rule.flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
            return (rule, try NSRegularExpression(pattern: rule.expression, options: options))
        }
    }

    func findings(in text: String, slackPolicy: RulePolicy? = nil) -> [String] {
        matchingRules(in: text, slackPolicy: slackPolicy).map { rule in
            slackPolicy?.rules[rule.id]?.label ?? rule.label
        }
    }

    func hasActiveSlackRules(_ policy: RulePolicy) -> Bool {
        policy.channels.slack && rules.contains { policy.rules[$0.rule.id]?.slack != false }
    }

    private func matchingRules(in text: String, slackPolicy: RulePolicy? = nil) -> [Rule] {
        guard slackPolicy?.channels.slack != false else { return [] }
        let content = text as NSString
        let range = NSRange(location: 0, length: content.length)
        let quotes = CharacterSet(charactersIn: "'\"")

        return rules.compactMap { rule, regex in
            guard slackPolicy?.rules[rule.id]?.slack != false else { return nil }
            var found = false
            regex.enumerateMatches(in: text, range: range) { match, _, stop in
                guard let match else { return }
                let captured = rule.groups.lazy.map { match.range(withName: $0) }
                    .first { $0.location != NSNotFound } ?? match.range
                let value = content.substring(with: captured)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: quotes)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, value != config.mask else { return }
                if rule.validator == .luhn, !passesCardChecksum(value) { return }
                found = true
                stop.pointee = true
            }
            return found ? rule : nil
        }
    }

    private func passesCardChecksum(_ value: String) -> Bool {
        let digits = value.utf8.filter { $0 != 32 && $0 != 45 }
        guard (13...19).contains(digits.count), Set(digits).count > 1,
              digits.allSatisfy({ (48...57).contains($0) }) else { return false }
        let total = digits.reversed().enumerated().reduce(0) { sum, item in
            let (index, digit) = item
            let weighted = (Int(digit) - 48) * (index.isMultiple(of: 2) ? 1 : 2)
            return sum + (weighted > 9 ? weighted - 9 : weighted)
        }
        return total.isMultiple(of: 10)
    }

    func checkCatalogExamples() -> Bool {
        var count = 0
        for rule in config.rules {
            for (expected, examples) in [(true, rule.examples.match), (false, rule.examples.ignore)] {
                for (index, text) in examples.enumerated() {
                    let detected = matchingRules(in: text).contains { $0.id == rule.id }
                    guard detected == expected else {
                        print("Catalog example \(rule.id) \(expected ? "match" : "ignore") \(index + 1) failed.")
                        return false
                    }
                    count += 1
                }
            }
        }
        for (index, example) in config.regression.enumerated() {
            guard matchingRules(in: example.text).map(\.id) == example.ids else {
                print("Catalog regression \(index + 1) failed.")
                return false
            }
            count += 1
        }
        print("macOS: \(config.rules.count) rules, \(count) shared checks passed.")
        return true
    }
}
