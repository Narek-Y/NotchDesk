import Foundation

func record(_ event: String, _ tool: String = "request_permissions", _ session: String = "test") -> [String: Any] {
    ["event": event, "tool": tool, "session_hash": session, "time": "2026-11-27T18:00:00.000Z"]
}
let formatter = ISO8601DateFormatter()
let testNow = formatter.date(from: "2026-11-27T18:00:01Z")!
var state = CodexHookState()
state.consume(record("PostToolUse"))
assert(state.pending(now: testNow) == nil)
state.consume(record("PreToolUse", "Bash"))
assert(state.pending(now: testNow) == nil)
state.consume(record("PreToolUse"))
assert(state.pending(now: testNow)?.message == "Codex needs your approval")
state.consume(record("PreToolUse"))
state.consume(record("PostToolUse"))
assert(state.pending(now: testNow) != nil)
state.consume(record("PostToolUse"))
assert(state.pending(now: testNow) == nil)
state.consume(record("PreToolUse", "request_permissions", "one"))
state.consume(record("PreToolUse", "request_permissions", "two"))
state.consume(record("Stop", "", "one"))
assert(state.pending(now: testNow) != nil)
state.consume(record("PostToolUse", "request_permissions", "two"))
assert(state.pending(now: testNow) == nil)
state.consume(record("PreToolUse", "request_user_input"))
assert(state.pending(now: testNow)?.message == "Codex needs your answer")
state.consume(record("Stop"))
assert(state.pending(now: testNow) == nil)
state.consume(record("PreToolUse", "request_user_input_async"))
assert(state.pending(now: testNow) == nil)
state.consume(record("PreToolUse"))
assert(state.pending(now: testNow.addingTimeInterval(CodexHookState.lifetime)) == nil)
print("PASS: permission lifecycle, parallel calls, session isolation, stop cleanup, synchronous questions, async exclusion, stale expiry")
