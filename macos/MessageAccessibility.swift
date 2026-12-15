import ApplicationServices
import Foundation

enum ProtectedApp: CaseIterable {
    case slack, chatGPT

    var name: String { self == .slack ? "Slack" : "ChatGPT" }

    var bundleIDs: [String] {
        switch self {
        case .slack: ["com.tinyspeck.slackmacgap"]
        case .chatGPT: ["com.openai.chat", "com.openai.codex"]
        }
    }

    func isSendButton(_ labels: [String]) -> Bool {
        switch self {
        case .slack:
            labels.contains { ["send now", "send message", "gửi ngay", "gửi tin nhắn"].contains($0) }
        case .chatGPT:
            labels.contains { [
                "send", "send message", "send prompt", "submit prompt", "composer-submit-button",
                "send-button", "gửi", "gửi tin nhắn", "gửi lời nhắc",
            ].contains($0) }
        }
    }

    func isEditor(_ labels: [String]) -> Bool {
        switch self {
        case .slack:
            labels.contains { $0.hasPrefix("message ") || $0.hasPrefix("reply") || $0.hasPrefix("tin nhắn") }
        case .chatGPT:
            labels.contains { [
                "ask anything", "ask anything…", "message", "message chatgpt", "work with chatgpt",
                "prompt", "prompt-textarea", "composer-input", "hỏi bất cứ điều gì",
            ].contains($0) }
        }
    }
}

struct MessageAccessibility {
    enum SendAttempt {
        case otherControl
        case unreadable
        case draft(String)
    }

    private struct Node {
        let element: AXUIElement
        let role: String
        let labels: [String]
        let parent: AXUIElement?
        let enabled: Bool
    }

    private static let slackComposers: Set<String> = ["composer", "message composer", "thread composer"]
    private static let containers: Set<String> = ["AXGroup", "AXUnknown", "AXScrollArea", "AXLayoutArea", "AXToolbar"]
    private static let boundaries: Set<String> = ["AXWindow", "AXWebArea", "AXApplication"]
    private let system = AXUIElementCreateSystemWide()

    init() {
        AXUIElementSetMessagingTimeout(system, 0.025)
    }

    func draftAtSendButton(_ point: CGPoint, pid: pid_t, app: ProtectedApp) -> SendAttempt {
        let deadline = DispatchTime.now() + .milliseconds(140)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit, belongs(hit, to: pid) else { return .otherControl }

        var current: AXUIElement? = hit
        var button: Node?
        for _ in 0..<10 {
            guard DispatchTime.now() < deadline, let element = current, let node = readNode(element),
                  !Self.boundaries.contains(node.role) else { break }
            if node.role == kAXButtonRole {
                guard node.enabled, app.isSendButton(node.labels) else { return .otherControl }
                button = node
                break
            }
            current = node.parent
        }
        guard let button else { return .otherControl }

        if app == .chatGPT, let editor = focusedEditor(pid: pid),
           app.isEditor(editor.labels), let text = draftText(editor.element) {
            return .draft(text)
        }
        current = button.parent
        for _ in 0..<8 {
            guard DispatchTime.now() < deadline, let element = current, let node = readNode(element),
                  !Self.boundaries.contains(node.role) else { break }
            if app == .chatGPT || !Self.slackComposers.isDisjoint(with: node.labels) {
                if let editor = draftEditor(in: element, app: app, deadline: deadline),
                   let text = draftText(editor) {
                    return .draft(text)
                }
                if app == .slack { break }
            }
            current = node.parent
        }
        return .unreadable
    }

    func draftAtSendKey(pid: pid_t, app: ProtectedApp, command: Bool) -> SendAttempt {
        let deadline = DispatchTime.now() + .milliseconds(140)
        guard let editor = focusedEditor(pid: pid) else { return .otherControl }
        var current = editor.parent
        var foundComposer = false
        for _ in 0..<8 {
            guard DispatchTime.now() < deadline, let element = current, let node = readNode(element),
                  !Self.boundaries.contains(node.role) else { break }
            if app == .slack, !Self.slackComposers.isDisjoint(with: node.labels) {
                if !command, let parent = node.parent, returnAddsLine(nextTo: parent, deadline: deadline) {
                    return .otherControl
                }
                foundComposer = true
                break
            }
            if app == .chatGPT, hasSendButton(in: element, app: app, deadline: deadline) {
                foundComposer = true
                break
            }
            current = node.parent
        }
        guard foundComposer || (app == .chatGPT && app.isEditor(editor.labels)) else { return .otherControl }
        guard let text = draftText(editor.element) else { return .unreadable }
        return .draft(text)
    }

    private func returnAddsLine(nextTo parent: AXUIElement, deadline: DispatchTime) -> Bool {
        children(of: parent).contains { child in
            guard DispatchTime.now() < deadline, let node = readNode(child), node.role == kAXButtonRole else { return false }
            return node.labels.contains { ["return to add a new line", "enter to add a new line"].contains($0) }
        }
    }

    private func draftEditor(in container: AXUIElement, app: ProtectedApp, deadline: DispatchTime) -> AXUIElement? {
        var editors: [Node] = []
        visitChildren(of: container, deadline: deadline) { node in
            if isWritableEditor(node) { editors.append(node) }
            return false
        }
        let named = editors.filter { app.isEditor($0.labels) }
        if named.count == 1 { return named[0].element }
        guard named.isEmpty else { return nil }

        // Slack may expose a second, unlabeled editor next to the message field.
        // An empty auxiliary field should never make a populated draft ambiguous.
        let populated = editors.filter {
            DispatchTime.now() < deadline && !(draftText($0.element) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if populated.count == 1 { return populated[0].element }
        if editors.count == 1 { return editors[0].element }
        return nil
    }

    private func hasSendButton(in container: AXUIElement, app: ProtectedApp, deadline: DispatchTime) -> Bool {
        visitChildren(of: container, deadline: deadline) { node in
            node.role == kAXButtonRole && node.enabled && app.isSendButton(node.labels)
        }
    }

    @discardableResult
    private func visitChildren(of container: AXUIElement, deadline: DispatchTime, visit: (Node) -> Bool) -> Bool {
        var pending = children(of: container)
        var visited = 0
        while let element = pending.popLast(), visited < 48, DispatchTime.now() < deadline {
            visited += 1
            guard let node = readNode(element) else { continue }
            if visit(node) { return true }
            if Self.containers.contains(node.role) { pending.append(contentsOf: children(of: element)) }
        }
        return false
    }

    private func focusedEditor(pid: pid_t) -> Node? {
        let application = AXUIElementCreateApplication(pid)
        guard let element = axElement(value(kAXFocusedUIElementAttribute, in: application)),
              belongs(element, to: pid), let node = readNode(element), isWritableEditor(node) else { return nil }
        return node
    }

    private func isWritableEditor(_ node: Node) -> Bool {
        guard node.role == kAXTextAreaRole || node.role == kAXTextFieldRole else { return false }
        var writable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(node.element, kAXValueAttribute as CFString, &writable) == .success
            && writable.boolValue
    }

    private func draftText(_ element: AXUIElement) -> String? {
        value(kAXValueAttribute, in: element) as? String
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        value(kAXChildrenAttribute, in: element) as? [AXUIElement] ?? []
    }

    private func belongs(_ element: AXUIElement, to pid: pid_t) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == pid
    }

    private func readNode(_ element: AXUIElement) -> Node? {
        let attributes = [
            kAXRoleAttribute, kAXParentAttribute, kAXEnabledAttribute,
            kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute,
            kAXHelpAttribute, kAXPlaceholderValueAttribute,
        ]
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &result) == .success,
              let items = result as? [Any], items.count == attributes.count, let role = items[0] as? String else {
            return nil
        }
        let labels = items.dropFirst(3).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return Node(element: element, role: role, labels: labels, parent: axElement(items[1] as CFTypeRef), enabled: items[2] as? Bool != false)
    }

    private func value(_ attribute: String, in element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private func axElement(_ item: CFTypeRef?) -> AXUIElement? {
        guard let item, CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        return (item as! AXUIElement)
    }
}
