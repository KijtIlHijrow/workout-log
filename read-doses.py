"""Print the Doses log from Supabase. Uses the service key in ~/.secrets/workout-log.env (on this PC only, never in the repo).
Usage: py -3 read-doses.py [--since 2026-12-01]   -> the entries, then the last 7 and 28 days per item, and the last use of each site
       py -3 read-doses.py --json                 -> every row as saved"""
import collections, datetime, json, os, sys, urllib.request
env = dict(l.strip().split("=", 1) for l in open(os.path.expanduser("~/.secrets/workout-log.env")) if "=" in l)
key, rows = env["SUPABASE_SERVICE_KEY"], []
while True:  # the server gives at most 1000 rows a call
    req = urllib.request.Request(env["SUPABASE_URL"] + "/rest/v1/doses?select=id,data,updated_at&order=id&limit=1000&offset=%d" % len(rows),
                                 headers={"apikey": key, "Authorization": "Bearer " + key})
    page = json.load(urllib.request.urlopen(req)); rows += page
    if len(page) < 1000: break
if "--json" in sys.argv:
    print(json.dumps(rows, indent=1)); sys.exit()
since = sys.argv[sys.argv.index("--since") + 1] if "--since" in sys.argv else ""
log = sorted((r["data"] for r in rows if r["id"].startswith("e-") and not r["data"].get("deleted")), key=lambda d: d["at"])


def mg(i):
    return i["amt"] * i["strength"] if i.get("strength") and i["unit"] in ("ml", "tablets") else None


for d in log:
    if d["local"] >= since:
        print(d["local"].replace("T", " "), (d["site"] or "tablet").ljust(8), "; ".join(
            f"{i['name']} {i['amt']:g} {i['unit']}" + (f" ({mg(i):.4g} mg)" if mg(i) else "") for i in d["items"]))
now = datetime.datetime.now(datetime.timezone.utc)
for days in (7, 28):
    tot = collections.defaultdict(lambda: [0, 0])
    for d in log:
        if now - datetime.datetime.fromisoformat(d["at"].replace("Z", "+00:00")) <= datetime.timedelta(days=days):
            for i in d["items"]:
                k = (i["name"], "mg" if mg(i) else i["unit"]); tot[k][0] += 1; tot[k][1] += mg(i) or i["amt"]
    print(f"\nLast {days} days:", "; ".join(f"{n} {v:.4g} {u} in {c} doses" for (n, u), (c, v) in sorted(tot.items())) or "nothing logged")
last = {d["site"]: d["local"][:10] for d in log if d["site"]}
print("\nLast use of each site:", ", ".join(f"{s} {t}" for s, t in sorted(last.items(), key=lambda x: x[1])) or "none")
