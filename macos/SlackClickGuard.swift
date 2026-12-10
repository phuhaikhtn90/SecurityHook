import AppKit
import ApplicationServices

final class SlackClickGuard {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pid: pid_t?
    private var blockedPress = false
    private let accessibility = SlackAccessibility()
    private let scanner: CredentialScanner
    private let report: (String) -> Void
    private let warn: ([String], CGPoint) -> Void

    init(scanner: CredentialScanner, report: @escaping (String) -> Void, warn: @escaping ([String], CGPoint) -> Void) {
        self.scanner = scanner
        self.report = report
        self.warn = warn
    }

    func connect(to target: pid_t) {
        if target == pid, let tap, CFMachPortIsValid(tap) { return }
        disconnect()
        let mouseEvents = [CGEventType.leftMouseDown, .leftMouseUp].reduce(CGEventMask(0)) {
            $0 | (1 << $1.rawValue)
        }
        guard let newTap = CGEvent.tapCreateForPid(
            pid: target, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mouseEvents,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let guardApp = Unmanaged<SlackClickGuard>.fromOpaque(context).takeUnretainedValue()
                return guardApp.allow(type, event: event) ? Unmanaged.passUnretained(event) : nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            report("Không thể theo dõi nút Send của Slack")
            return
        }
        guard let newSource = CFMachPortCreateRunLoopSource(nil, newTap, 0) else {
            CFMachPortInvalidate(newTap)
            report("Không thể theo dõi nút Send của Slack")
            return
        }
        tap = newTap
        source = newSource
        pid = target
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        report("Đang theo dõi nút Send của Slack")
    }

    func disconnect() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        pid = nil
        blockedPress = false
    }

    private func allow(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout {
            blockedPress = false
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            report("Có thao tác gửi không được kiểm tra do Slack phản hồi chậm")
        } else if type == .tapDisabledByUserInput {
            blockedPress = false
            report("macOS đã tạm dừng theo dõi. Thoát và mở lại SecurityHook.")
        }
        if type == .leftMouseUp {
            defer { blockedPress = false }
            return !blockedPress
        }
        guard type == .leftMouseDown else { return true }
        blockedPress = false
        guard let pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              !event.flags.contains(.maskControl) else { return true }

        let location = event.location
        switch accessibility.draftAtSendButton(location, pid: pid) {
        case .otherControl:
            return true
        case .unreadable:
            report("Lần bấm Send gần nhất: không đọc được bản nháp")
            return true
        case .draft(let text):
            let kinds = scanner.findings(in: text)
            blockedPress = !kinds.isEmpty
            report(blockedPress ? "Lần kiểm tra gần nhất: đã chặn gửi" : "Lần kiểm tra gần nhất: có thể gửi")
            if blockedPress {
                DispatchQueue.main.async { [warn] in warn(kinds, location) }
            }
            return !blockedPress
        }
    }
}
