import Darwin
import EndpointSecurity
import Foundation
import os

private let logger = Logger(subsystem: "vn.securityhook.slack-desktop.endpointsecurity", category: "attachments")

private func tokenString(_ token: es_string_token_t) -> String {
    String(decoding: UnsafeBufferPointer(
        start: UnsafeRawPointer(token.data)?.assumingMemoryBound(to: UInt8.self), count: token.length
    ), as: UTF8.self)
}

private final class PendingOpen: @unchecked Sendable {
    private let client: OpaquePointer
    private let message: UnsafePointer<es_message_t>
    private let lock = NSLock()
    private var responded = false

    init(client: OpaquePointer, message: UnsafePointer<es_message_t>) {
        self.client = client
        self.message = message
        es_retain_message(message)
    }

    deinit { es_release_message(message) }

    func respond(_ decision: AttachmentPolicy.Decision) {
        lock.lock()
        guard !responded else { lock.unlock(); return }
        responded = true
        let result = es_respond_flags_result(client, message, decision == .allow ? UInt32.max : 0, false)
        lock.unlock()
        if result != ES_RESPOND_RESULT_SUCCESS {
            logger.error("Could not respond to a Slack file-open event.")
        } else if decision == .sensitive {
            logger.notice("Blocked Slack file: sensitive pattern detected.")
        } else if decision == .unscannable {
            logger.notice("Blocked Slack file: unable to finish scanning.")
        }
    }
}

private final class AttachmentMonitor: @unchecked Sendable {
    private let policy: AttachmentPolicy
    private let work = DispatchQueue(label: "securityhook.attachments.scan", qos: .userInitiated, attributes: .concurrent)
    private let deadlines = DispatchQueue(label: "securityhook.attachments.deadlines", qos: .userInteractive)
    private let parallelism = DispatchSemaphore(value: 4)
    private let ticks: mach_timebase_info_data_t
    private var homes: [uid_t: String] = [:]

    init(policy: AttachmentPolicy) {
        self.policy = policy
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        self.ticks = timebase
    }

    func handle(client: OpaquePointer, message: UnsafePointer<es_message_t>) {
        let event = message.pointee
        guard event.event_type == ES_EVENT_TYPE_AUTH_OPEN else { return }
        let process = event.process.pointee
        guard AttachmentPolicy.isSlack(team: tokenString(process.team_id), signingID: tokenString(process.signing_id)) else {
            let result = es_respond_flags_result(client, message, UInt32.max, false)
            if result == ES_RESPOND_RESULT_SUCCESS {
                var token = process.audit_token
                _ = es_mute_process(client, &token)
            }
            return
        }

        let fileOpen = event.event.open
        let file = fileOpen.file.pointee
        guard fileOpen.fflag & FREAD != 0, file.stat.st_mode & S_IFMT == S_IFREG, !file.path_truncated else {
            _ = es_respond_flags_result(client, message, UInt32.max, false)
            return
        }
        let path = tokenString(file.path)
        guard let home = homeDirectory(uid: audit_token_to_euid(process.audit_token)),
              AttachmentPolicy.covers(path: path, home: home) else {
            _ = es_respond_flags_result(client, message, UInt32.max, false)
            return
        }

        let slackPolicy = RulePolicy.load()
        guard policy.scanner.hasActiveSlackRules(slackPolicy) else {
            _ = es_respond_flags_result(client, message, UInt32.max, false)
            return
        }
        let now = mach_absolute_time()
        let remainingTicks = event.deadline > now ? event.deadline - now : 0
        let remaining = Double(remainingTicks) * Double(ticks.numer) / Double(ticks.denom)
        let budget = min(0.25, (remaining - 50_000_000) / 1_000_000_000)
        guard budget > 0, parallelism.wait(timeout: .now()) == .success else {
            _ = es_respond_flags_result(client, message, 0, false)
            logger.notice("Blocked Slack file: scan deadline or concurrency limit.")
            return
        }

        let pending = PendingOpen(client: client, message: message)
        let expected = file.stat
        deadlines.asyncAfter(deadline: .now() + budget) { [weak pending] in
            pending?.respond(.unscannable)
        }
        work.async { [self] in
            defer { parallelism.signal() }
            autoreleasepool { pending.respond(policy.check(path: path, expected: expected, slackPolicy: slackPolicy)) }
        }
    }

    private func homeDirectory(uid: uid_t) -> String? {
        guard uid >= 501 else { return nil }
        if let home = homes[uid] { return home }
        guard let entry = getpwuid(uid), let directory = entry.pointee.pw_dir else { return nil }
        let home = String(cString: directory)
        homes[uid] = home
        return home
    }
}

private func testPDF(_ text: String?) -> Data {
    let stream = text.map { "BT /F1 12 Tf 30 150 Td (\($0)) Tj ET\n" } ?? ""
    let objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)endstream",
    ]
    var pdf = "%PDF-1.4\n"
    var offsets: [Int] = []
    for (index, object) in objects.enumerated() {
        offsets.append(pdf.utf8.count)
        pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
    }
    let xref = pdf.utf8.count
    pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
    for offset in offsets {
        pdf += String(format: "%010d 00000 n \n", offset)
    }
    pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    return Data(pdf.utf8)
}

private func checkPolicy(_ policy: AttachmentPolicy) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let samples: [(String, Data, AttachmentPolicy.Decision)] = [
        ("clean.txt", Data("Meeting agenda".utf8), .allow),
        ("sensitive.env", Data("password=DEMO_ONLY_123".utf8), .sensitive),
        ("unicode.txt", "Mật khẩu: DEMO_ONLY_123".data(using: .utf16)!, .sensitive),
        ("binary.txt", Data([0xff, 0x00, 0x01]), .unscannable),
        ("oversized.txt", Data(repeating: 65, count: 512 * 1024 + 1), .unscannable),
        ("clean.pdf", testPDF("Meeting agenda"), .allow),
        ("sensitive.PDF", testPDF("password: 123456"), .sensitive),
        ("no-text.pdf", testPDF(nil), .unscannable),
        ("malformed.pdf", Data("This is not a PDF".utf8), .unscannable),
        ("oversized.pdf", Data(repeating: 65, count: 5 * 1024 * 1024 + 1), .unscannable),
    ]
    for (name, contents, expected) in samples {
        let url = dir.appendingPathComponent(name)
        try contents.write(to: url)
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0, policy.check(path: url.path, expected: metadata) == expected else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
    let clean = dir.appendingPathComponent("clean.txt")
    let link = dir.appendingPathComponent("link.txt")
    var metadata = stat()
    guard lstat(clean.path, &metadata) == 0 else { throw CocoaError(.fileReadUnknown) }
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: clean)
    guard policy.check(path: link.path, expected: metadata) == .unscannable,
          policy.check(path: dir.appendingPathComponent("sensitive.env").path, expected: metadata) == .unscannable,
          AttachmentPolicy.covers(path: "/Users/test/Downloads/.env.local", home: "/Users/test"),
          !AttachmentPolicy.covers(path: "/Users/test/Library/Slack/cache.txt", home: "/Users/test"),
          AttachmentPolicy.covers(path: "/Users/test/Documents/example.PDF", home: "/Users/test"),
          AttachmentPolicy.covers(path: "/Users/test/Documents/example.docx", home: "/Users/test"),
          !AttachmentPolicy.covers(path: "/Users/test/Downloads/../Library/example.txt", home: "/Users/test"),
          !AttachmentPolicy.isSlack(team: "unknown", signingID: "com.tinyspeck.slackmacgap"),
          AttachmentPolicy.isSlack(team: "BQR82RBBHL", signingID: "com.tinyspeck.slackmacgap.helper") else {
        throw CocoaError(.fileReadCorruptFile)
    }
    print("Attachment policy: \(samples.count + 9) checks passed.")
}

do {
    let argument = CommandLine.arguments.dropFirst()
    let test = argument.first == "--self-test"
    let testCatalog = test && argument.count == 2 ? argument.last.map { URL(fileURLWithPath: $0) } : nil
    guard let url = testCatalog ?? Bundle.main.url(forResource: "rules", withExtension: "json") else {
        throw CocoaError(.fileNoSuchFile)
    }
    let policy = AttachmentPolicy(scanner: try CredentialScanner(url: url))
    if test {
        try checkPolicy(policy)
        exit(EXIT_SUCCESS)
    }
    let monitor = AttachmentMonitor(policy: policy)
    var client: OpaquePointer?
    let result = es_new_client(&client) { client, message in
        monitor.handle(client: client, message: message)
    }
    guard result == ES_NEW_CLIENT_RESULT_SUCCESS, let client else {
        logger.error("Endpoint Security client unavailable: \(result.rawValue, privacy: .public)")
        exit(EXIT_FAILURE)
    }
    var event = ES_EVENT_TYPE_AUTH_OPEN
    guard es_subscribe(client, &event, 1) == ES_RETURN_SUCCESS else {
        logger.error("Could not subscribe to Slack file-open events.")
        _ = es_delete_client(client)
        exit(EXIT_FAILURE)
    }
    logger.notice("Slack file-open protection is running.")
    dispatchMain()
} catch {
    logger.error("Unable to start SecurityHook file scanning.")
    exit(EXIT_FAILURE)
}
