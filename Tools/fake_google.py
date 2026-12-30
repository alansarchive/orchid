"""A stand-in for Google, used by the tests. Everything is made up and kept in memory; every change is printed."""
import json, sys, uuid
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

now = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0)
iso = lambda d: d.strftime("%Y-%m-%dT%H:%M:%SZ")
ME = "me@example.com"
at = now + timedelta(hours=1)
first = at - timedelta(days=14)
events = {}
series = {"id": "sync", "summary": "Team sync", "start": {"dateTime": iso(first)}, "end": {"dateTime": iso(first + timedelta(minutes=45))}, "recurrence": ["RRULE:FREQ=WEEKLY"]}
PEOPLE = [("Jordan Lee", "jordan@example.com"), ("Jo Park", "jo.park@example.com"), ("Sam Rivera", "sam@example.com")]

TASKS = [{"id": f"0000000{i}-0000-4000-8000-000000000000", "markdown": t, "taskInfo": {"state": "todo", **x}, "location": {"type": "document", "documentId": "d1", "title": "School"}} for i, (t, x) in enumerate([
    ("Read [chapter 4](https://example.com) - 45 min", {"scheduleDate": (datetime.now() - timedelta(hours=4)).strftime("%Y-%m-%d")}), ("Send the **draft**", {"deadlineDate": "2030-01-05"}), ("**Call the bank - 20 min**", {}), ("Run 5-10 min", {})])]

# Years of old tasks, as a real Craft has: they mustn't hold anything up.
TASKS += [{"id": f"1{i:07d}-0000-4000-8000-000000000000", "markdown": f"Old note number {i} about the reading, the hall and what to ask the office next time, with [a link](https://example.com/{i}) and   more", "taskInfo": {"state": "todo" if i % 3 else "done"},
           "completedAt": None if i % 3 else iso(now - timedelta(days=i % 120)), "location": {"type": "document", "documentId": f"old{i % 200}", "title": f"Attic {i % 200}"}} for i in range(4000)]
# Craft can list a repeating task twice.
TASKS.append(TASKS[-1])

def shown():
    out = [e for e in events.values() if "recurrence" not in e]
    if "UNTIL" not in series["recurrence"][0]:
        out.append({"id": "sync_1", "recurringEventId": "sync", "summary": series["summary"], "originalStartTime": {"dateTime": iso(at)},
                    "start": {"dateTime": iso(at)}, "end": {"dateTime": iso(at + timedelta(minutes=45))}, "organizer": {"email": ME, "self": True}})
    return out

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, o, status=200):
        b = json.dumps(o).encode()
        self.send_response(status); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def go(self):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}; p = [unquote(x) for x in u.path.split("/")[1:]]
        n = int(self.headers.get("Content-Length") or 0); body = json.loads(self.rfile.read(n)) if n else {}
        m = self.command
        if p[0] == "calendar" and m != "GET": print("CHANGE", m, "/".join(p[3:]), "sendUpdates=" + q.get("sendUpdates", "?"), json.dumps(body, sort_keys=True), flush=True)
        if p[0] == "craft" and p[-1] == "blocks":
            if m != "GET": print("CRAFT PAGE CHANGED", flush=True)
            def b(t, **k): return {"type": "text", "id": uuid.uuid4().hex, "markdown": t, **k}
            return self.send({"type": "page", "id": q["id"], "title": {"markdown": "A page"}, "content": [b("## Where it's going", textStyle="h2"), b("A **calmer** [spring](https://example.com)"), b("Not a thought", listStyle="task"), b("What's on the horizon", textStyle="h2"), b("- March 2027: hand it over", listStyle="bullet")]})
        if p[0] == "craft":
            if m == "PUT":
                for t in body["tasksToUpdate"]:
                    print("CRAFT", json.dumps(t, sort_keys=True), flush=True)
                    k = next(x for x in TASKS if x["id"] == t["id"]); k["taskInfo"].update(t.get("taskInfo", {})); k["markdown"] = t.get("markdown", k["markdown"])
                    if k["taskInfo"]["state"] == "done": k["completedAt"] = iso(datetime.now(timezone.utc))
            return self.send({"items": TASKS})
        if p[0] == "places":
            return self.send({"suggestions": [{"placePrediction": {"placeId": "p1", "text": {"text": "Blue Door Books, 12 Main St"}, "structuredFormat": {"mainText": {"text": "Blue Door Books"}, "secondaryText": {"text": "12 Main St"}}}}]})
        if p[0] == "people":
            who = PEOPLE[:1] if "otherContacts" not in p else []
            return self.send({p[-1]: [{"names": [{"displayName": a}], "emailAddresses": [{"value": b}]} for a, b in who]})
        if p[0] == "gmail":
            if p[-1] == "messages": return self.send({"messages": [{"id": str(i)} for i in range(6)]})
            a, b = PEOPLE[int(p[-1]) % 3]; return self.send({"payload": {"headers": [{"name": "From", "value": f'"{a}" <{b}>'}]}})
        if "calendarList" in p: return self.send({"items": [{"id": ME, "summary": ME, "accessRole": "owner", "backgroundColor": "#5fe0c8"}]})
        if m == "GET" and p[-1] == "events": return self.send({"items": shown() if q.get("singleEvents") else [series]})
        id = p[-1]
        if m == "GET": return self.send(series if id == "sync" else events[id])
        if m == "POST": id = uuid.uuid4().hex; events[id] = {"id": id, "organizer": {"email": ME, "self": True}}
        if m == "DELETE": events.pop(id, None); return self.send({})
        e = series if id == "sync" else events[id]
        for k, v in body.items(): e[k] = {a: b for a, b in v.items() if b is not None} if isinstance(v, dict) else v
        c = body.get("conferenceData", 0)
        if c is None: e.pop("hangoutLink", None)
        elif c: e["hangoutLink"] = "https://meet.google.com/abc-defg-hij"
        self.send(e)
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = go

ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8765), H).serve_forever()
