import AppKit
import ApplicationServices

struct PendingApproval {
    let message: String
}

// Inspect only the visible Codex window and require an unambiguous button pair.
enum CodexApprovalReader {
    enum Decision { case approve, reject }

    static func respond(_ decision: Decision) -> Bool {
        guard AXIsProcessTrusted(),
              let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.openai.codex" }) else { return false }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement] else { return false }
        for window in windows.prefix(8) {
            var nodes = [window]
            var approve: [AXUIElement] = []
            var reject: [AXUIElement] = []
            var seen = 0
            while let node = nodes.popLast(), seen < 600 {
                seen += 1
                if string(node, kAXRoleAttribute) == kAXButtonRole as String {
                    let name = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
                        .map { string(node, $0) }.first(where: { !$0.isEmpty })?
                        .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                    if ["approve", "approve once", "allow", "allow once", "grant access"].contains(name) { approve.append(node) }
                    if ["deny", "reject", "decline", "don't allow", "cancel"].contains(name) { reject.append(node) }
                }
                var children: CFTypeRef?
                if AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &children) == .success,
                   let elements = children as? [AXUIElement] { nodes.append(contentsOf: elements) }
            }
            guard approve.count == 1, reject.count == 1 else { continue }
            return AXUIElementPerformAction(decision == .approve ? approve[0] : reject[0], kAXPressAction as CFString) == .success
        }
        return false
    }

    static func pending() -> PendingApproval? {
        guard AXIsProcessTrusted(),
              let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.openai.codex" }) else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement] else { return nil }
        for window in windows.prefix(8) {
            var nodes = [window]
            var seen = 0
            var labels: [String] = []
            var approveCount = 0
            var rejectCount = 0
            while let node = nodes.popLast(), seen < 600 {
                seen += 1
                let role = string(node, kAXRoleAttribute)
                let label = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
                    .map { string(node, $0) }.first(where: { !$0.isEmpty }) ?? ""
                if role == kAXButtonRole as String {
                    let name = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if ["approve", "approve once", "allow", "allow once", "grant access"].contains(name) { approveCount += 1 }
                    if ["deny", "reject", "decline", "don't allow", "cancel"].contains(name) { rejectCount += 1 }
                }
                if !label.isEmpty, label.count < 220 { labels.append(label) }
                var children: CFTypeRef?
                if AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &children) == .success,
                   let elements = children as? [AXUIElement] { nodes.append(contentsOf: elements) }
            }
            guard approveCount == 1, rejectCount == 1 else { continue }
            let message = labels.first(where: {
                $0.localizedCaseInsensitiveContains("approval") || $0.localizedCaseInsensitiveContains("permission")
            }) ?? "Codex needs your approval"
            return PendingApproval(message: message)
        }
        return nil
    }
    private static func string(_ element: AXUIElement, _ key: String) -> String {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success else { return "" }
        return raw as? String ?? ""
    }
}
