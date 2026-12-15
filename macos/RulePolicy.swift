import Darwin
import Foundation

struct RulePolicy: Decodable {
    struct Override: Decodable {
        let label: String?
        let slack: Bool?
        let codex: Bool?
    }

    struct Channels: Decodable {
        let slack: Bool
        let codex: Bool
    }

    let version: Int
    let channels: Channels
    let rules: [String: Override]
    static let defaults = Self(version: 1, channels: .init(slack: true, codex: true), rules: [:])

    static func load(bundle: Bundle = .main) -> Self {
        guard let path = bundle.object(forInfoDictionaryKey: "SecurityHookPolicyPath") as? String else { return .defaults }
        return load(path: path)
    }

    static func load(path: String) -> Self {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return .defaults }
        defer { close(fd) }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
              (1...65536).contains(metadata.st_size) else { return .defaults }
        var bytes = Data(count: Int(metadata.st_size) + 1)
        let count = bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard count == Int(metadata.st_size), let policy = try? JSONDecoder().decode(Self.self, from: bytes.prefix(count)),
              policy.version == 1, policy.rules.values.allSatisfy({ rule in
                  guard let label = rule.label else { return true }
                  return !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && label.count <= 120
                      && !label.unicodeScalars.contains { $0.value < 32 }
              }) else { return .defaults }
        return policy
    }
}
