#!/usr/bin/env python3
# Stands in for Claude Code in the tests: answers each question in the same stream of JSON lines.
import sys, json, time
a = sys.argv
need = [("--permission-mode", "dontAsk"), ("--permission-prompts", "none"), ("--model", "claude-opus-5-6")]
bad = [f for f, v in need if f not in a or a[a.index(f) + 1] != v] + [f for f in ["--restricted", "--allowedTools"] if f not in a]
def out(o): print(json.dumps(o), flush=True)
def ev(e): out({"type": "stream_event", "event": e, "parent_tool_use_id": None})
for line in sys.stdin:
    m = json.loads(line)
    if m["type"] == "control_request":
        out({"type": "result", "subtype": "success", "is_error": False, "result": "", "session_id": "s1"}); continue
    said = m["message"]["content"][0]["text"]
    out({"type": "system", "subtype": "init", "session_id": "s1", "tools": ["WebSearch", "mcp__x__send"], "mcp_servers": []})
    if "fail" in said.split("</orchid>")[-1]:
        out({"type": "result", "subtype": "error", "is_error": True, "result": "Not logged in. Please run /login", "session_id": "s1"}); continue
    ev({"type": "content_block_start", "content_block": {"type": "thinking"}}); time.sleep(.5)
    ev({"type": "content_block_start", "content_block": {"type": "text"}})
    good = "Stand-up" in said and "Email the registrar" in said and not bad
    text = ("Your day looks **open** after lunch.\n\n- Stand-up is at 9:30\n- Email the registrar takes 15 minutes\n\nWould you like it before *Lunch*?" if good else "WRONG " + " ".join(bad))
    for i in range(0, len(text), 6):
        ev({"type": "content_block_delta", "delta": {"type": "text_delta", "text": text[i:i + 6]}}); time.sleep(.02)
    out({"type": "result", "subtype": "success", "is_error": False, "result": text, "session_id": "s1"})
