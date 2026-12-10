import ApplicationServices
import Foundation

struct SlackAccessibility {
    enum SendAttempt {
        case otherControl
        case unreadable
        case draft(String)
    }

    private static let sendNames: Set<String> = ["send now", "send message"]
    private static let composerNames: Set<String> = ["composer", "message composer", "thread composer"]
    private static let labelAttributes = [
        kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute,
    ]
    private static let containers: Set<String> = ["AXGroup", "AXUnknown", "AXScrollArea", "AXLayoutArea"]
    private let system = AXUIElementCreateSystemWide()

    init() {
        // The event tap has a limited time to return the original event.
        AXUIElementSetMessagingTimeout(system, 0.025)
    }

    func draftAtSendButton(_ point: CGPoint, pid: pid_t) -> SendAttempt {
        let deadline = DispatchTime.now() + .milliseconds(90)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return .otherControl }
        var owner: pid_t = 0
        guard AXUIElementGetPid(hit, &owner) == .success, owner == pid else { return .otherControl }

        let attributes = [kAXRoleAttribute, kAXParentAttribute, kAXEnabledAttribute] + Self.labelAttributes
        var current: AXUIElement? = hit
        var sawSend = false
        for _ in 0..<9 {
            guard DispatchTime.now() < deadline, let node = current else { break }
            let info = values(attributes, in: node)
            let role = info.first as? String
            if role == kAXWindowRole || role == "AXWebArea" { break }
            let labels = info.dropFirst(3).compactMap { $0 as? String }.map { $0.lowercased() }
            if !sawSend && role == kAXButtonRole {
                guard info[2] as? Bool != false, !Self.sendNames.isDisjoint(with: labels) else {
                    return .otherControl
                }
                sawSend = true
            }
            if sawSend && !Self.composerNames.isDisjoint(with: labels) {
                guard let editor = draftEditor(in: node, deadline: deadline),
                      DispatchTime.now() < deadline,
                      let text = value(kAXValueAttribute, in: editor) as? String else { return .unreadable }
                return .draft(text)
            }
            current = axElement(info[1])
        }
        return sawSend ? .unreadable : .otherControl
    }

    private func draftEditor(in composer: AXUIElement, deadline: DispatchTime) -> AXUIElement? {
        let attributes = [kAXRoleAttribute, kAXChildrenAttribute]
        var pending = value(kAXChildrenAttribute, in: composer) as? [AXUIElement] ?? []
        var result: AXUIElement?
        var visited = 0
        while !pending.isEmpty {
            guard visited < 24, DispatchTime.now() < deadline else { return nil }
            let node = pending.removeFirst()
            visited += 1
            let info = values(attributes, in: node)
            guard let role = info[0] as? String else { return nil }
            if role == kAXTextAreaRole {
                var writable: DarwinBoolean = false
                guard AXUIElementIsAttributeSettable(node, kAXValueAttribute as CFString, &writable) == .success,
                      writable.boolValue else { continue }
                guard result == nil else { return nil }
                result = node
            } else if Self.containers.contains(role) {
                pending.append(contentsOf: info[1] as? [AXUIElement] ?? [])
            }
        }
        return result
    }

    private func value(_ attribute: String, in element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private func values(_ attributes: [String], in element: AXUIElement) -> [Any] {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &result) == .success,
              let items = result as? [Any], items.count == attributes.count else {
            return Array(repeating: NSNull(), count: attributes.count)
        }
        return items
    }

    private func axElement(_ item: Any) -> AXUIElement? {
        let object = item as CFTypeRef
        guard CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        return (object as! AXUIElement)
    }
}
