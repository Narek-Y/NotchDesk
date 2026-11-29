#!/usr/bin/python3
"""Passive Codex hook probe: records event names, never permission decisions."""
import datetime, hashlib, json, os, pathlib, sys

def main():
    payload = json.load(sys.stdin)
    record = {
        'time': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'event': payload.get('hook_event_name', ''),
        'tool': payload.get('tool_name', ''),
        'session_hash': hashlib.sha256(str(payload.get('session_id', '')).encode()).hexdigest()[:16],
    }
    directory = pathlib.Path(__file__).resolve().parents[1] / '.build' / 'hook-probe'
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd = os.open(directory / 'events.jsonl', os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    with os.fdopen(fd, 'a') as stream:
        stream.write(json.dumps(record) + '\n')

if __name__ == '__main__':
    try:
        main()
    except Exception:
        # A diagnostic must never block a user's task.
        pass
