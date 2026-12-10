import AppKit
import ApplicationServices

private final class SecurityHookApp: NSObject, NSApplicationDelegate {
    private static let slackBundleID = "com.tinyspeck.slackmacgap"
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem(title: "Đang khởi động", action: nil, keyEquivalent: "")
    private let permission = NSMenuItem(
        title: "Cấp quyền Accessibility…", action: #selector(requestAccessibility), keyEquivalent: ""
    )
    private var clickGuard: SlackClickGuard?
    private var timer: Timer?
    private var warning: NSPanel?
    private var dismissWarning: DispatchWorkItem?
    private let scanner: CredentialScanner

    init(scanner: CredentialScanner) {
        self.scanner = scanner
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let button = statusItem.button
        button?.image = NSImage(systemSymbolName: "shield", accessibilityDescription: "SecurityHook")
        button?.toolTip = "SecurityHook cho Slack"
        let menu = NSMenu()
        menu.addItem(status)
        permission.target = self
        menu.addItem(permission)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Thoát SecurityHook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        statusItem.menu = menu
        clickGuard = SlackClickGuard(scanner: scanner, report: { [weak self] message in
            self?.status.title = message
        }, warn: { [weak self] kinds, location in
            self?.showWarning(kinds, at: location)
        })
        updateConnection()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.updateConnection()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        clickGuard?.disconnect()
    }

    @objc private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
        updateConnection()
    }

    private func updateConnection() {
        let trusted = AXIsProcessTrusted()
        permission.isHidden = trusted
        guard trusted else {
            clickGuard?.disconnect()
            status.title = "Chưa hoạt động · Cần quyền Accessibility"
            return
        }
        guard let slack = NSRunningApplication.runningApplications(withBundleIdentifier: Self.slackBundleID).first else {
            clickGuard?.disconnect()
            status.title = "Đang chờ Slack desktop"
            return
        }
        clickGuard?.connect(to: slack.processIdentifier)
    }

    private func showWarning(_ kinds: [String], at quartzPoint: CGPoint) {
        dismissWarning?.cancel()
        warning?.orderOut(nil)

        let message = "SecurityHook đã chặn gửi vì phát hiện "
            + kinds.joined(separator: ", ") + ". Hãy che hoặc xóa giá trị nhạy cảm rồi bấm Send lại."
        let label = NSTextField(wrappingLabelWithString: message)
        label.textColor = .labelColor
        label.font = .systemFont(ofSize: 14, weight: .medium)
        let inset: CGFloat = 16
        let width: CGFloat = 360
        let labelWidth = width - 2 * inset
        label.preferredMaxLayoutWidth = labelWidth
        let height = ceil(label.fittingSize.height) + 2 * inset
        let point = CGPoint(x: quartzPoint.x, y: CGFloat(CGDisplayBounds(CGMainDisplayID()).height) - quartzPoint.y)
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let x = min(max(point.x - width + 32, visible.minX), visible.maxX - width)
        let y = min(max(point.y + 20, visible.minY), visible.maxY - height)
        let panel = NSPanel(
            contentRect: NSRect(x: x, y: y, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .windowBackgroundColor
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        label.frame = CGRect(x: inset, y: inset, width: labelWidth, height: height - 2 * inset)
        panel.contentView?.addSubview(label)
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        warning = panel
        let work = DispatchWorkItem { [weak panel] in panel?.orderOut(nil) }
        dismissWarning = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }
}

private func selfTest(_ scanner: CredentialScanner) -> Bool {
    let cases: [(String, [String])] = [
        ("Hẹn gặp cả nhóm lúc 10 giờ.", []),
        ("password=[REDACTED]", []),
        ("Cookie: [REDACTED]", []),
        ("password=DEMO_ONLY_123", ["Mật khẩu / token có nhãn"]),
        ("access_token=\"demo sample\"", ["Mật khẩu / token có nhãn"]),
        ("curl -b 'session=demo'", ["Cookie"]),
        ("Authorization: Bearer SampleOnlyValue01", ["Token Bearer"]),
        ("xoxb-DEMO-1234567890", ["Token theo định dạng"]),
        ("-----BEGIN OPENSSH PRIVATE KEY-----\nfake\n-----END OPENSSH PRIVATE KEY-----", ["Khóa riêng"]),
        ("https://demo:DEMO_ONLY@example.invalid/", ["Mật khẩu trong URL"]),
        ("Token: ghp_ABCDEFGHIJabcdefghij\nCookie: session=test", ["Cookie", "Token theo định dạng"]),
        ("password=demo\n" + String(repeating: "Đ", count: 40_000), ["Mật khẩu / token có nhãn"]),
    ]
    for (index, sample) in cases.enumerated() {
        guard scanner.findings(in: sample.0) == sample.1 else {
            FileHandle.standardError.write(Data("Scanner test \(index + 1) failed.\n".utf8))
            return false
        }
    }
    print("\(cases.count) scanner checks passed.")
    return true
}

do {
    guard let rulesURL = Bundle.main.url(forResource: "rules", withExtension: "json") else {
        throw CocoaError(.fileNoSuchFile)
    }
    let scanner = try CredentialScanner(url: rulesURL)
    if CommandLine.arguments.dropFirst() == ["--self-test"] {
        exit(selfTest(scanner) ? 0 : 1)
    }
    let app = NSApplication.shared
    let delegate = SecurityHookApp(scanner: scanner)
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
} catch {
    FileHandle.standardError.write(Data("SecurityHook không tải được bộ quy tắc quét.\n".utf8))
    exit(1)
}
