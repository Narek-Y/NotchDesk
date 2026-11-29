import Foundation

struct PendingApproval {
    let message: String
    let canRespond: Bool
}

// Passive, trusted hook events. Never infer requests from chat text or click
// another application's buttons. Decisions remain in the Codex request UI.
struct CodexHookState {
    struct Waiting {
        var count: Int
        var started: Date
        var tool: String
    }
    private(set) var waiting: [String: Waiting] = [:]
    private(set) var lastEvent: Date?
    static let lifetime: TimeInterval = 30 * 60

    mutating func consume(_ record: [String: Any]) {
        guard let event = record["event"] as? String,
              let session = record["session_hash"] as? String, !session.isEmpty,
              let timestamp = record["time"] as? String,
              let date = Self.parseDate(timestamp) else { return }
        lastEvent = date
        if event == "Stop" || event == "Interrupt" || event == "SessionEnd" {
            waiting = waiting.filter { !$0.key.hasPrefix(session + ":") }
            return
        }
        guard let tool = record["tool"] as? String,
              ["request_permissions", "request_user_input"].contains(tool) else { return }
        let key = session + ":" + tool
        if event == "PreToolUse" {
            if var value = waiting[key] { value.count += 1; waiting[key] = value }
            else { waiting[key] = Waiting(count: 1, started: date, tool: tool) }
        } else if event == "PostToolUse", var value = waiting[key] {
            value.count -= 1
            if value.count <= 0 { waiting.removeValue(forKey: key) }
            else { waiting[key] = value }
        }
    }

    func pending(now: Date) -> PendingApproval? {
        guard let value = waiting.values.filter({
            now.timeIntervalSince($0.started) >= 0 && now.timeIntervalSince($0.started) < Self.lifetime
        }).min(by: { $0.started < $1.started }) else { return nil }
        return PendingApproval(message: value.tool == "request_permissions"
            ? "Codex needs your approval" : "Codex needs your answer", canRespond: false)
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }
}

enum CodexApprovalReader {
    enum Decision { case approve, reject }
    private static let lock = NSLock()
    private static var cachedData: Data?
    private static var state = CodexHookState()

    private static var eventURL: URL? {
        guard let path = Bundle.main.object(forInfoDictionaryKey: "NotchDeskHookEventsPath") as? String else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func pending() -> PendingApproval? {
        lock.lock(); defer { lock.unlock() }
        guard let url = eventURL, let file = try? FileHandle(forReadingFrom: url) else {
            state = CodexHookState(); cachedData = nil; return nil
        }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return nil }
        let start = size > 2_000_000 ? size - 2_000_000 : 0
        try? file.seek(toOffset: start)
        guard var data = try? file.readToEnd() else { return nil }
        if start > 0, let newline = data.firstIndex(of: 10) { data.removeSubrange(...newline) }
        if data != cachedData {
            var updated = CodexHookState()
            // Ignore an incomplete last line during an append.
            let lines = data.split(separator: 10, omittingEmptySubsequences: false)
            for line in lines.dropLast() {
                if let record = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] {
                    updated.consume(record)
                }
            }
            state = updated; cachedData = data
        }
        return state.pending(now: Date())
    }

    static func diagnostic() -> String {
        guard let url = eventURL, FileManager.default.fileExists(atPath: url.path) else {
            return "Approval hooks: waiting for first event"
        }
        return "Approval hooks: connected"
    }

    static func respond(_ decision: Decision) -> Bool { false }
}
