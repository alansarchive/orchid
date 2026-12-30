#!/usr/bin/env python3
# Stands in for Claude Code in the tests: answers each question in the same stream of JSON lines.
import sys, json, time, re
from datetime import date, datetime, timedelta
a = sys.argv
need = [("--permission-mode", "dontAsk"), ("--permission-prompts", "none"), ("--model", "claude-opus-5-6")]
bad = [f for f, v in need if f not in a or a[a.index(f) + 1] != v] + [f for f in ["--restricted", "--allowedTools", "--mcp-config"] if f not in a]
def out(o): print(json.dumps(o), flush=True)
def ev(e): out({"type": "stream_event", "event": e, "parent_tool_use_id": None})
def rpc(method, params, id):
    # Asks Orchid's own tools, over the same line.
    out({"type": "control_request", "request_id": f"r{id}", "request": {"subtype": "mcp_message", "server_name": "orchid", "message": {"jsonrpc": "2.0", "id": id, "method": method, "params": params}}})
    while True:
        r = json.loads(sys.stdin.readline())
        if r["type"] == "control_response" and r["response"]["request_id"] == f"r{id}": return r["response"]["response"]["mcp_response"]["result"]
n = 0
heard = ""
def tool(name, a):
    global n; n += 1
    ev({"type": "content_block_start", "content_block": {"type": "tool_use", "name": "mcp__orchid__" + name}})
    r = rpc("tools/call", {"name": name, "arguments": a}, 100 + n)
    return r["content"][0]["text"], r.get("isError")
def say(text):
    ev({"type": "content_block_start", "content_block": {"type": "text"}})
    for i in range(0, len(text), 6):
        ev({"type": "content_block_delta", "delta": {"type": "text_delta", "text": text[i:i + 6]}}); time.sleep(.02)
    out({"type": "result", "subtype": "success", "is_error": False, "result": text, "session_id": "s1"})
# The one that only checks names has no tools at all.
names = "--no-session-persistence" in a
if names: bad = [f for f, v in need if a[a.index(f) + 1] != v] + [f for f in ["--restricted", "--strict-mcp-config"] if f not in a] + [f for f in ["--allowedTools", "--mcp-config"] if f in a] + (["tools"] if a[a.index("--tools") + 1] else [])
while line := sys.stdin.readline():
    m = json.loads(line)
    if names:
        if m["type"] == "user":
            t = m["message"]["content"][0]["text"]; time.sleep(1)
            say('[{"heard": "Korea group", "right": "Choria group"}, {"heard": "nowhere", "right": "x"}]' if not bad and "tell the Korea group" in t.split("<dictated>")[1] and "Stand-up" in t else "[]")
        continue
    if m["type"] == "control_request" and m["request"]["subtype"] == "initialize":
        rpc("initialize", {"protocolVersion": "2025-11-25"}, 1)
        if len(rpc("tools/list", {}, 2)["tools"]) != 15: bad.append("tools")
        continue
    if m["type"] == "control_request":
        out({"type": "result", "subtype": "success", "is_error": False, "result": "", "session_id": "s1"}); continue
    said = m["message"]["content"][0]["text"]
    heard += said  # what it remembers is only sent again once it changed
    out({"type": "system", "subtype": "init", "session_id": "s1", "tools": ["WebSearch", "mcp__x__send"], "mcp_servers": []})
    if "fail" in said.split("</orchid>")[-1]:
        out({"type": "result", "subtype": "error", "is_error": True, "result": "Not logged in. Please run /login", "session_id": "s1"}); continue
    ask = said.split("</orchid>")[-1].strip()
    ev({"type": "content_block_start", "content_block": {"type": "thinking"}}); time.sleep(.5)
    if ask.startswith("Plan"):
        # Orchid's day starts at four.
        day = (datetime.now() - timedelta(hours=4)).date().isoformat()
        got, no = tool("look_up_calendar", {"from": day, "to": day})
        t = {k: re.search(r"\[(t\w+)\] " + k, said) for k in ["Email the registrar", "Write the project outline"]}
        wrong, refused = tool("propose_changes", {"changes": [{"action": "add_event", "title": "Walk", "start": day + "T11:00", "end": day + "T10:00"}]})
        made, no2 = tool("propose_changes", {"changes": [
            {"action": "add_event", "title": "Walk by the lake", "start": day + "T05:00", "end": day + "T06:00", "location": "Echo Park"},
            {"action": "change_task", "id": t["Email the registrar"][1], "day": day, "time": "07:00"},
            {"action": "change_task", "id": t["Write the project outline"][1], "minutes": 90}]})
        say("I put a walk first and the email right after it." if not no and refused and not no2 and "Walk by the lake" in made else "WRONG " + got + wrong + made); continue
    if ask.startswith("Remember"):
        got, no = tool("save_memory", {"note": "rules", "fact": "Walks go before nine."})
        key, refused = tool("save_memory", {"note": "rules", "fact": "The password is hunter22"})
        note, no2 = tool("read_memory", {"notes": ["reading-group"]})
        say("I wrote that down." if not no and refused and "Darkness" in note and "Leave the evenings free" in heard else "WRONG " + got + key + note); continue
    if ask.startswith("Read this"):
        parts = m["message"]["content"]
        got, no = tool("save_file", {"name": "Lake plan.md", "text": "# Lake\n"})
        out_, refused = tool("save_file", {"name": "../out.md", "text": "x"})
        listed, no2 = tool("list_files", {})
        say("That's a small picture. I saved a plan." if len(parts) == 2 and parts[1]["type"] == "image" and not no and refused and "Lake plan.md" in listed else "WRONG " + got + out_ + listed); continue
    if ask.startswith("Who wrote"):
        found, no = tool("beeper_search", {"words": "walk"})
        all_, no2 = tool("beeper_chats", {})
        maya, no3 = tool("beeper_read", {"chat": "!a"})
        kept, refused = tool("beeper_read", {"chat": "!c"})
        say("Maya asked to move the walk." if not (no or no2 or no3) and refused and "Maya" in found and "nine" in maya and "Reading group" in all_ and "Friday" not in found + all_ and "Landlord" not in found + all_ else "WRONG " + found + all_ + maya + kept); continue
    if ask.startswith("Tick"):
        got, no = tool("tick_task", {"id": re.search(r"\[(t\w+)\] Email the registrar", said)[1]})
        say("Done, that one is ticked." if not no and "accepted, done" in said else "WRONG " + got); continue
    good = "Stand-up" in said and "Email the registrar" in said and not bad
    text = ("Your day looks **open** after lunch.\n\n- Stand-up is at 9:30\n- Email the registrar takes 15 minutes\n\nWould you like it before *Lunch*?" if good else "WRONG " + " ".join(bad))
    say(text)
