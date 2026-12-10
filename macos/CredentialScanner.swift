import Foundation

struct CredentialScanner {
    private struct Rule: Decodable {
        let label: String
        let expression: String
        let ignoreCase: Bool
        let dotAll: Bool
        let captureGroups: [Int]
    }

    private struct Configuration: Decodable {
        let mask: String
        let rules: [Rule]
    }

    private let mask: String
    private let rules: [(rule: Rule, regex: NSRegularExpression)]

    init(url: URL) throws {
        let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url))
        mask = config.mask
        rules = try config.rules.map { rule in
            var options: NSRegularExpression.Options = []
            if rule.ignoreCase { options.insert(.caseInsensitive) }
            if rule.dotAll { options.insert(.dotMatchesLineSeparators) }
            return (rule, try NSRegularExpression(pattern: rule.expression, options: options))
        }
    }

    func findings(in text: String) -> [String] {
        let content = text as NSString
        let range = NSRange(location: 0, length: content.length)
        let quotes = CharacterSet(charactersIn: "'\"")

        return rules.compactMap { rule, regex in
            var found = false
            regex.enumerateMatches(in: text, range: range) { match, _, stop in
                guard let match else { return }
                let captured = rule.captureGroups.lazy
                    .map { match.range(at: $0) }
                    .first { $0.location != NSNotFound } ?? match.range
                let value = content.substring(with: captured)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: quotes)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty && value != mask {
                    found = true
                    stop.pointee = true
                }
            }
            return found ? rule.label : nil
        }
    }
}
