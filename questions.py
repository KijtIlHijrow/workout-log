"""Question pages in My Apps: put one on Keith's phone, and read his answers.
Uses the service key in ~/.secrets/workout-log.env (on this PC only, never in the repo).

py -3 questions.py push <page.html>    a page made from meeting-checklist.html (its MEETING block), or a .json file of the same shape.
                                       The same file serves the PC ring link and the phone. A push again updates the page and keeps the answers.
py -3 questions.py read [<slug>]       the answers of one page, or of every page
py -3 questions.py list                every page, with how many answers it has
py -3 questions.py remove <slug>       take a page off the phone (its answers stay in the database)

Optional on a question: short: "Damp" (its line in the list; else the whole question shows there), id: "damp".
An answer belongs to its question by id. With no id, the question's text is the id, so give an id before you change the text."""
import datetime, json, os, pathlib, re, subprocess, sys, urllib.error, urllib.request

TABLE = "questions"
LINK = re.compile(r"(https://|tel:)", re.I)
QUESTION_KEYS = {"id", "text", "short", "why", "info", "links", "answers"}


def slugify(s):
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")[:80]


def read_source(path):
    s = pathlib.Path(path).read_text(encoding="utf-8")
    if path.endswith(".json"):
        return json.loads(s)
    m = re.search(r"^const MEETING = (\{.*?^\});$", s, re.S | re.M)
    if not m:
        sys.exit("No MEETING block in " + path)
    # The block is JavaScript, not JSON. Node reads it with nothing else in reach.
    js = "process.stdout.write(JSON.stringify(require('vm').runInNewContext('('+require('fs').readFileSync(0,'utf8')+')',{},{timeout:2000})))"
    r = subprocess.run(["node", "-e", js], input=m[1].encode(), capture_output=True)
    if r.returncode:
        sys.exit("The MEETING block does not read as JavaScript:\n" + r.stderr.decode()[:600])
    return json.loads(r.stdout)


def links(found, where, dropped):
    keep = []
    for l in found or []:
        if LINK.match(l["url"]): keep.append({k: l[k] for k in ("label", "note", "url") if l.get(k)})
        else: dropped.append(f"{where}: {l['label']} ({l['url']})")
    return keep


def clean(m):
    """The page row the phone reads, and the links the phone cannot open. Stops on anything the phone page cannot show."""
    dropped, seen, sections = [], set(), []
    for s in m["sections"]:
        qs = []
        for q in s["questions"]:
            q = {"text": q} if isinstance(q, str) else q
            extra = set(q) - QUESTION_KEYS
            if extra: sys.exit(f"My Apps cannot show {sorted(extra)} on: {q['text']}")
            qid = q.get("id") or slugify(q["text"])
            if not qid or qid in seen: sys.exit(f"Two questions have the id '{qid}'. Give each its own id.")
            seen.add(qid)
            answers = [{k: a[k] for k in ("label", "say") if a.get(k)} for a in q.get("answers") or [{"label": "Asked"}, {"label": "Skip"}]]
            labels = [a["label"] for a in answers]
            if len(set(labels)) < len(labels): sys.exit("Two answers have the same label on: " + q["text"])
            qs.append({"id": qid, "text": q["text"], "answers": answers, **{k: q[k] for k in ("short", "why", "info") if q.get(k)},
                       "links": links(q.get("links"), q["text"], dropped)})
        sections.append({"heading": s["heading"], "view": s.get("view", ""), "questions": qs})
    if not seen: sys.exit("The page has no questions.")
    return {"title": m["title"], "meta": m.get("meta", ""), "links": links(m.get("links"), "Quick links", dropped), "sections": sections}, dropped


def ids(page):
    return {q["id"]: q["text"] for s in page.get("sections", []) for q in s["questions"]}


def report(slug, page, ans):
    print(f"{page['title']}  [{slug}]  {len([i for i in ids(page) if i in ans])} of {len(ids(page))} answered")
    for i, text in ids(page).items():
        if i in ans: print(f"  {text} → {ans[i].get('other', ans[i].get('label'))}")
    todo = [t for i, t in ids(page).items() if i not in ans]
    if todo: print("  Open: " + " | ".join(todo))


class Store:
    def __init__(self):
        env = dict(l.strip().split("=", 1) for l in open(os.path.expanduser("~/.secrets/workout-log.env")) if "=" in l)
        self.url, self.key = env["SUPABASE_URL"], env["SUPABASE_SERVICE_KEY"]

    def call(self, path, body=None, prefer=""):
        req = urllib.request.Request(self.url + path, data=None if body is None else json.dumps(body).encode(), headers={
            "apikey": self.key, "Authorization": "Bearer " + self.key, "Content-Type": "application/json", "Prefer": prefer})
        try:
            with urllib.request.urlopen(req, timeout=30) as r: s = r.read()
        except urllib.error.HTTPError as e:
            sys.exit(f"Supabase said {e.code}: {e.read().decode()[:400]}")
        return json.loads(s) if s else None

    def rows(self):
        got = []
        while True:  # the server gives at most 1000 rows a call
            page = self.call(f"/rest/v1/{TABLE}?select=id,data&order=id&limit=1000&offset={len(got)}"); got += page
            if len(page) < 1000: return {r["id"]: r["data"] for r in got}

    def put(self, row_id, data):
        users = self.call("/auth/v1/admin/users")["users"]
        if len(users) != 1: sys.exit(f"Expected one account, found {len(users)}.")
        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        self.call(f"/rest/v1/{TABLE}?on_conflict=user_id,id", [{"user_id": users[0]["id"], "id": row_id, "data": data, "updated_at": now}],
                  "resolution=merge-duplicates,return=minimal")


def main(args):
    cmd = args[0] if args else ""
    if cmd == "push" and len(args) == 2:
        m = read_source(args[1]); page, dropped = clean(m)
        slug = slugify(m.get("id") or m["title"])
        store = Store(); rows = store.rows(); old = rows.get("p-" + slug, {})
        lost = [t for i, t in ids(old).items() if i in rows.get("a-" + slug, {}).get("ans", {}) and i not in ids(page)]
        if lost: sys.exit("Not pushed. These answered questions would go: " + " | ".join(lost) + "\nGive the changed question its old id: " + ", ".join(i for i, t in ids(old).items() if t in lost))
        page["created"] = old.get("created") or datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        store.put("p-" + slug, page)
        print(f"On the phone: {page['title']}  [{slug}]  {len(ids(page))} questions")
        for d in dropped: print("Left out, the phone cannot open this link:", d)
        return
    if cmd in ("read", "list", "remove"):
        store = Store(); rows = store.rows()
        pages = {k[2:]: v for k, v in rows.items() if k.startswith("p-") and not v.get("deleted")}
        if len(args) > 1 and args[1] not in pages: sys.exit(f"No page '{args[1]}'. Pages: {', '.join(pages) or 'none'}")
        if cmd == "remove" and len(args) == 2:
            store.put("p-" + args[1], {"deleted": True}); print("Removed", args[1]); return
        if cmd != "remove":
            for slug, page in sorted(pages.items(), key=lambda p: p[1]["created"], reverse=True):
                ans = rows.get("a-" + slug, {}).get("ans", {})
                if cmd == "list": print(f"{slug}: {page['title']}, {len([i for i in ids(page) if i in ans])} of {len(ids(page))} answered")
                elif len(args) == 1 or args[1] == slug: report(slug, page, ans)
            if not pages: print("No pages.")
            return
    sys.exit(__doc__)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main(sys.argv[1:])
