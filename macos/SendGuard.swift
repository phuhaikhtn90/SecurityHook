import AppKit
import ApplicationServices

final class SendGuard {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pid: pid_t?
    private var blockedClick = false
    private var blockedKey: Int64?
    private let app: ProtectedApp
    private let accessibility = MessageAccessibility()
    private let scanner: CredentialScanner
    private let report: (String) -> Void
    private let warn: (String, CGPoint) -> Void

    init(app: ProtectedApp, scanner: CredentialScanner, report: @escaping (String) -> Void, warn: @escaping (String, CGPoint) -> Void) {
        self.app = app
        self.scanner = scanner
        self.report = report
        self.warn = warn
    }

    func connect(to target: pid_t) {
        if target == pid, let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap) { return }
        disconnect()
        let events = [CGEventType.leftMouseDown, .leftMouseUp, .keyDown, .keyUp].reduce(CGEventMask(0)) {
            $0 | (1 << $1.rawValue)
        }
        guard let newTap = CGEvent.tapCreateForPid(
            pid: target, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: events,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let guardApp = Unmanaged<SendGuard>.fromOpaque(context).takeUnretainedValue()
                return guardApp.allow(type, event: event) ? Unmanaged.passUnretained(event) : nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            report("Could not monitor send actions")
            return
        }
        guard let newSource = CFMachPortCreateRunLoopSource(nil, newTap, 0) else {
            CFMachPortInvalidate(newTap)
            report("Could not monitor send actions")
            return
        }
        tap = newTap
        source = newSource
        pid = target
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        report("Monitoring send buttons and shortcuts")
    }

    func disconnect() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        pid = nil
        blockedClick = false
        blockedKey = nil
    }

    private func allow(_ type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            blockedClick = false
            blockedKey = nil
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            report("Monitoring was interrupted. Try again with sample data.")
            return true
        case .leftMouseUp:
            defer { blockedClick = false }
            return !blockedClick
        case .keyUp:
            guard blockedKey == event.getIntegerValueField(.keyboardEventKeycode) else { return true }
            blockedKey = nil
            return false
        default:
            break
        }

        guard let pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return true }
        switch type {
        case .leftMouseDown:
            blockedClick = false
            guard !event.flags.contains(.maskControl) else { return true }
            blockedClick = shouldBlock(accessibility.draftAtSendButton(event.location, pid: pid, app: app), at: event.location)
            return !blockedClick
        case .keyDown:
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            guard key == 36 || key == 76 else { return true } // Return or keypad Enter
            if blockedKey == key && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return false }
            if blockedKey == key { blockedKey = nil }
            guard event.flags.intersection([.maskShift, .maskAlternate, .maskControl]).isEmpty else { return true }
            let attempt = accessibility.draftAtSendKey(pid: pid, app: app, command: event.flags.contains(.maskCommand))
            if shouldBlock(attempt, at: event.location) {
                blockedKey = key
                return false
            }
            return true
        default:
            return true
        }
    }

    private func shouldBlock(_ attempt: MessageAccessibility.SendAttempt, at location: CGPoint) -> Bool {
        let policy = app == .slack ? RulePolicy.load() : nil
        if let policy, !scanner.hasActiveSlackRules(policy) { return false }
        let message: String
        switch attempt {
        case .otherControl:
            return false
        case .unreadable:
            message = "SecurityHook stopped the send action because it could not read the draft."
            report("Send stopped · Could not read the draft")
        case .draft(let text):
            let kinds = scanner.findings(in: text, slackPolicy: policy)
            guard !kinds.isEmpty else {
                report("Last scan · Send allowed")
                return false
            }
            message = "SecurityHook blocked this message after detecting " + kinds.joined(separator: ", ")
                + ". Redact or remove sensitive values before sending again."
            report("Last scan · Send blocked")
        }
        DispatchQueue.main.async { [warn] in warn(message, location) }
        return true
    }
}
