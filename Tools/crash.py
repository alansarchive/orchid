"""Prints why the app crashed and where, from a macOS crash report."""
import json, sys
head, body = open(sys.argv[1]).read().split("\n", 1)
r = json.loads(body)
print("CRASH", r.get("exception"), r.get("asi"))
images = r["usedImages"]
for f in r["threads"][r["faultingThread"]]["frames"][:30]:
    print("CRASH", images[f["imageIndex"]].get("name"), f.get("symbol"), f.get("sourceFile"), f.get("sourceLine"))
