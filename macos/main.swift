import AppKit
import ApplicationServices

private final class SecurityHookApp: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem(title: "Starting", action: nil, keyEquivalent: "")
    private let permission = NSMenuItem(
        title: "Grant Accessibility access…", action: #selector(requestAccessibility), keyEquivalent: ""
    )
    private var guards: [ProtectedApp: SendGuard] = [:]
    private var appStatuses: [ProtectedApp: NSMenuItem] = [:]
    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var warning: NSPanel?
    private var dismissWarning: DispatchWorkItem?
    private let scanner: CredentialScanner
    private let attachmentStatus = NSMenuItem(title: "Slack attachments · Endpoint Security development build", action: nil, keyEquivalent: "")
    private let attachmentLabel = NSTextField(wrappingLabelWithString: "Slack attachments · Endpoint Security development build")
    private var attachmentWindow: NSWindow?
    private lazy var endpointExtension = EndpointExtension { [weak self] message in
        self?.attachmentStatus.title = message
        self?.attachmentLabel.stringValue = message
    }

    init(scanner: CredentialScanner) {
        self.scanner = scanner
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let button = statusItem.button
        button?.image = NSImage(systemSymbolName: "shield", accessibilityDescription: "SecurityHook")
        button?.toolTip = "SecurityHook for Slack and ChatGPT"
        let menu = NSMenu()
        menu.addItem(status)
        for app in ProtectedApp.allCases {
            let item = NSMenuItem(title: app.name, action: nil, keyEquivalent: "")
            appStatuses[app] = item
            menu.addItem(item)
            guards[app] = SendGuard(app: app, scanner: scanner, report: { [weak self] message in
                self?.appStatuses[app]?.title = "\(app.name) · \(message)"
            }, warn: { [weak self] message, location in
                self?.showWarning(message, at: location)
            })
        }
        permission.target = self
        menu.addItem(permission)
        if EndpointExtension.isEmbedded {
            menu.addItem(.separator())
            menu.addItem(attachmentStatus)
            let settings = NSMenuItem(title: "Slack attachment scanning…", action: #selector(showAttachmentSettings), keyEquivalent: "")
            settings.target = self
            menu.addItem(settings)
            let activate = NSMenuItem(title: "Enable Slack attachment scanning…", action: #selector(activateAttachments), keyEquivalent: "")
            let deactivate = NSMenuItem(title: "Disable Slack attachment scanning…", action: #selector(deactivateAttachments), keyEquivalent: "")
            for item in [activate, deactivate] {
                item.target = self
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit SecurityHook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        statusItem.menu = menu
        updateConnection()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateConnection() }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.updateConnection()
        }
        if EndpointExtension.isEmbedded {
            showAttachmentSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if EndpointExtension.isEmbedded { showAttachmentSettings() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        guards.values.forEach { $0.disconnect() }
    }

    @objc private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options as CFDictionary)
        updateConnection()
    }

    @objc private func activateAttachments() { endpointExtension.activate() }

    @objc private func deactivateAttachments() { endpointExtension.deactivate() }

    @objc private func showAttachmentSettings() {
        if attachmentWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 440, height: 160),
                styleMask: [.titled, .closable], backing: .buffered, defer: false
            )
            window.title = "SecurityHook — Slack attachment scanning"
            window.isReleasedWhenClosed = false
            let enable = NSButton(title: "Enable Slack attachment scanning…", target: self, action: #selector(activateAttachments))
            let disable = NSButton(title: "Disable Slack attachment scanning…", target: self, action: #selector(deactivateAttachments))
            let buttons = NSStackView(views: [enable, disable])
            buttons.spacing = 10
            let stack = NSStackView(views: [attachmentLabel, buttons])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 16
            stack.translatesAutoresizingMaskIntoConstraints = false
            if let content = window.contentView {
                content.addSubview(stack)
                NSLayoutConstraint.activate([
                    stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
                    stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
                    stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
                ])
            }
            window.center()
            attachmentWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        attachmentWindow?.makeKeyAndOrderFront(nil)
    }

    private func updateConnection() {
        let trusted = AXIsProcessTrusted()
        permission.isHidden = trusted
        status.title = trusted ? "Local scanning · \(scanner.ruleCount) rules" : "Inactive · Accessibility access required"
        let frontmost = NSWorkspace.shared.frontmostApplication
        for app in ProtectedApp.allCases {
            guard trusted else {
                guards[app]?.disconnect()
                appStatuses[app]?.title = app.name
                continue
            }
            let running = app.bundleIDs.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            let target = running.first { $0.processIdentifier == frontmost?.processIdentifier } ?? running.first
            if let target {
                guards[app]?.connect(to: target.processIdentifier)
            } else {
                guards[app]?.disconnect()
                appStatuses[app]?.title = "\(app.name) · Waiting for the app to open"
            }
        }
    }

    private func showWarning(_ message: String, at quartzPoint: CGPoint) {
        dismissWarning?.cancel()
        warning?.orderOut(nil)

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
        ("password=DEMO_ONLY_123", ["Labeled password or token"]),
        ("password=`DEMO_ONLY_123`", ["Labeled password or token"]),
        ("Đây là pass của tôi\npassword=`DEMO_ONLY_123`", ["Labeled password or token"]),
        ("Đây là pass của tôi\npassword=DEMO_ONLY_123", ["Labeled password or token"]),
        ("password=`[REDACTED]`", []),
        ("access_token=\"demo sample\"", ["Labeled password or token"]),
        ("curl -b 'session=demo'", ["Cookie"]),
        ("Authorization: Bearer SampleOnlyValue01", ["Bearer token"]),
        ("xoxb-DEMO-1234567890", ["Token with a known format"]),
        ("-----BEGIN OPENSSH PRIVATE KEY-----\nfake\n-----END OPENSSH PRIVATE KEY-----", ["Private key"]),
        ("https://demo:DEMO_ONLY@example.invalid/", ["Password in a URL"]),
        ("Token: ghp_ABCDEFGHIJabcdefghij\nCookie: session=test", ["Cookie", "Token with a known format"]),
        ("password=demo\n" + String(repeating: "Đ", count: 40_000), ["Labeled password or token"]),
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
        exit(scanner.checkCatalogExamples() && selfTest(scanner) ? 0 : 1)
    }
    let app = NSApplication.shared
    let delegate = SecurityHookApp(scanner: scanner)
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
} catch {
    FileHandle.standardError.write(Data("SecurityHook could not load the detection rules.\n".utf8))
    exit(1)
}
