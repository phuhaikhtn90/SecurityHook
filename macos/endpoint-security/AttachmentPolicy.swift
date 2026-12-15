import Darwin
import Foundation
import PDFKit

struct AttachmentPolicy {
    enum Decision: Equatable { case allow, sensitive, unscannable }

    private static let slackTeam = "BQR82RBBHL"
    private static let slackSigningIDs: Set<String> = [
        "com.tinyspeck.slackmacgap", "com.tinyspeck.slackmacgap.helper",
    ]
    private static let folders = ["Desktop", "Documents", "Downloads"]
    private static let extensions: Set<String> = [
        "txt", "md", "log", "csv", "tsv", "json", "jsonl", "toml", "yaml", "yml", "ini", "conf",
        "env", "properties", "sql", "xml", "html", "sh", "zsh", "py", "js", "ts", "swift", "pem", "key",
    ]
    private static let maxTextBytes = 512 * 1024
    private static let maxPDFBytes = 5 * 1024 * 1024
    private static let maxPDFPages = 30
    let scanner: CredentialScanner

    static func isSlack(team: String, signingID: String) -> Bool {
        team == slackTeam && slackSigningIDs.contains(signingID)
    }

    static func covers(path: String, home: String) -> Bool {
        guard home != "/", path.hasPrefix(home + "/"),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return false }
        let relative = path.dropFirst(home.count + 1)
        guard let folder = relative.split(separator: "/").first, folders.contains(String(folder)) else { return false }
        let name = (path as NSString).lastPathComponent.lowercased()
        return isPDF(path) || OfficeText.extensions.contains((name as NSString).pathExtension) || name == ".env" || name.hasPrefix(".env.") || extensions.contains((name as NSString).pathExtension)
    }

    func check(path: String, expected: stat, slackPolicy: RulePolicy? = nil) -> Decision {
        if let slackPolicy, !scanner.hasActiveSlackRules(slackPolicy) { return .allow }
        let pdf = Self.isPDF(path)
        let ext = (path as NSString).pathExtension.lowercased()
        let office = OfficeText.extensions.contains(ext)
        let maxBytes = pdf || office ? Self.maxPDFBytes : Self.maxTextBytes
        guard expected.st_size >= 0, expected.st_size <= maxBytes else { return .unscannable }
        let fd = path.withCString { open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK) }
        guard fd >= 0 else { return .unscannable }
        defer { close(fd) }

        var actual = stat()
        guard fstat(fd, &actual) == 0, sameFile(actual, expected), actual.st_uid == expected.st_uid else {
            return .unscannable
        }

        var bytes = [UInt8](repeating: 0, count: Int(actual.st_size))
        var offset = 0
        while offset < bytes.count {
            let amount = bytes.withUnsafeMutableBytes { buffer in
                read(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
            }
            guard amount > 0 else { return .unscannable }
            offset += amount
        }
        var after = stat()
        guard fstat(fd, &after) == 0, sameFile(after, actual) else { return .unscannable }

        if pdf { return checkPDF(Data(bytes), slackPolicy: slackPolicy) }
        if office {
            guard let parts = OfficeText.extract(Data(bytes), extension: ext) else { return .unscannable }
            return parts.contains { !scanner.findings(in: $0, slackPolicy: slackPolicy).isEmpty } ? .sensitive : .allow
        }

        let text: String?
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            text = String(bytes: bytes, encoding: .utf16)
        } else {
            text = String(bytes: bytes, encoding: .utf8)
        }
        guard let text, !text.contains("\0") else { return .unscannable }
        return scanner.findings(in: text, slackPolicy: slackPolicy).isEmpty ? .allow : .sensitive
    }

    private static func isPDF(_ path: String) -> Bool {
        (path as NSString).pathExtension.lowercased() == "pdf"
    }

    private func checkPDF(_ data: Data, slackPolicy: RulePolicy?) -> Decision {
        guard let document = PDFDocument(data: data), !document.isLocked,
              (1...Self.maxPDFPages).contains(document.pageCount) else { return .unscannable }
        var remainingBytes = Self.maxTextBytes
        var sawUnreadablePage = false
        for index in 0..<document.pageCount {
            guard let text = document.page(at: index)?.string,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !text.contains("\0") else {
                sawUnreadablePage = true
                continue
            }
            remainingBytes -= text.utf8.count
            guard remainingBytes >= 0 else { return .unscannable }
            if !scanner.findings(in: text, slackPolicy: slackPolicy).isEmpty { return .sensitive }
        }
        return sawUnreadablePage ? .unscannable : .allow
    }

    private func sameFile(_ a: stat, _ b: stat) -> Bool {
        (a.st_mode & S_IFMT) == S_IFREG &&
        a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
        a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
        a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
    }
}
