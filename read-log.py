"""Print every saved workout as JSON. Uses the Supabase service key in ~/.secrets/workout-log.env (on this PC only, never in the repo).
Usage: py -3 read-log.py            -> all sessions
       py -3 read-log.py --since 2026-12-01"""
import json, os, sys, urllib.request
env = dict(l.strip().split("=", 1) for l in open(os.path.expanduser("~/.secrets/workout-log.env")) if "=" in l)
q = "select=id,data,updated_at&order=id"
if "--since" in sys.argv:
    q += "&id=gte." + sys.argv[sys.argv.index("--since") + 1]
req = urllib.request.Request(env["SUPABASE_URL"] + "/rest/v1/sessions?" + q,
    headers={"apikey": env["SUPABASE_SERVICE_KEY"], "Authorization": "Bearer " + env["SUPABASE_SERVICE_KEY"]})
print(json.dumps(json.load(urllib.request.urlopen(req)), indent=1))
