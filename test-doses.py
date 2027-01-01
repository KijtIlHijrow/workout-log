"""Test the Doses page (doses/index.html) in headless Chrome with a fake sign-in, a fake online table and made-up items.
Usage (PC, from this folder): py -3 test-doses.py <screenshot folder>. Nothing goes online. Exits 1 if a check fails."""
import datetime, json, pathlib, sys
from playwright.sync_api import sync_playwright

app = pathlib.Path(__file__).resolve().parent
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
fails = []


def check(name, ok, extra=""):
    print("PASS" if ok else "FAIL", name, extra)
    if not ok: fails.append(name)


def past(days, hhmm="08:10"):
    return (datetime.date.today() - datetime.timedelta(days=days)).isoformat() + "T" + hhmm


def entry(days, site, items, kind="inj"):
    l = past(days)
    return {"at": datetime.datetime.fromisoformat(l).astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"),
            "local": l, "kind": kind, "site": site, "items": items}


A = {"id": "a", "name": "Item A", "unit": "ml", "strength": 200}
B = {"id": "b", "name": "Item B", "unit": "ml", "strength": 100}
ROWS = {"items": {"list": [dict(A, kind="inj", amt=1), dict(B, kind="inj", amt=0.5),
                           {"id": "c", "name": "Item C", "kind": "inj", "unit": "IU", "strength": None, "amt": 3},
                           {"id": "t", "name": "Item T", "kind": "tab", "unit": "mg", "strength": None, "amt": 5}]},
        "e-1": entry(2, "l-glute", [dict(A, amt=0.714), dict(B, amt=0.476)]),
        "e-2": entry(4, "r-glute", [dict(A, amt=0.7)]),
        "e-3": entry(1, "l-belly", [{"id": "c", "name": "Item C", "unit": "IU", "strength": None, "amt": 3}])}
# window.DB is the online table. window.OFFLINE makes every call fail. PostgREST gives at most 1000 rows a call, as here.
STUB = """window.DB=window.DB||%s;window.OFFLINE=false;window.supabase={createClient:function(){return {
auth:{getSession:function(){return Promise.resolve({data:{session:{}}})}},
from:function(t){if(t!=='doses')throw Error(t);var q={select:function(){return q},order:function(){return q},
 range:function(a,b){return Promise.resolve(OFFLINE?{error:{}}:{data:Object.keys(DB).sort().slice(a,Math.min(b+1,a+1000)).map(function(k){return {id:k,data:JSON.parse(JSON.stringify(DB[k]))}})})},
 upsert:function(r){if(OFFLINE)return Promise.resolve({error:{}});DB[r.id]=JSON.parse(JSON.stringify(r.data));return Promise.resolve({})}};return q}}}};"""


def serve(route):
    path = route.request.url.split("http://t/")[1].split("?")[0]
    f = app / (path + "index.html" if path.endswith("/") else path)
    route.fulfill(path=str(f)) if f.is_file() else route.fulfill(status=404)


with sync_playwright() as p:
    b = p.chromium.launch(channel="chrome")
    errs = []

    def page(ctx, rows=ROWS):
        pg = ctx.new_page()
        pg.route("**/supabase.min.js", lambda r: r.fulfill(body=STUB % json.dumps(rows), content_type="text/javascript"))
        pg.route("http://t/**", serve)
        pg.on("pageerror", lambda e: errs.append(str(e)))
        pg.goto("http://t/doses/"); pg.wait_for_selector("#save")
        pg.wait_for_function("document.getElementById('status').textContent==='Saved'")
        return pg

    cx = b.new_context(viewport={"width": 375, "height": 800}, color_scheme="dark")
    pg = page(cx)
    db = lambda: pg.evaluate("DB")
    new = lambda: [k for k in db() if k.startswith("e-") and k not in ROWS]
    msg = lambda: pg.inner_text("#msg")
    synced = lambda: pg.wait_for_function("document.getElementById('status').textContent==='Saved'")

    check("site shows days since last use", "2d" in pg.inner_text("#site-l-glute") and "4d" in pg.inner_text("#site-r-glute"))
    check("L quad is next before its first use, not belly or a delt", "next" in pg.inner_text("#site-l-quad") and not any("next" in pg.inner_text("#site-" + s) for s in ("r-glute", "l-belly", "l-delt")))
    check("nothing is ticked at the start", pg.locator(".item input").count() == 0)
    pg.click("#save"); check("no site: refused", "site first" in msg())
    pg.click("#site-r-glute"); pg.click("#save"); check("no item: refused", "what you take" in msg())
    pg.click("#pick-a"); pg.click("#pick-b")
    check("amounts start from the last entry", pg.input_value("#amt-a") == "0.714" and pg.input_value("#amt-b") == "0.476")
    check("mg and site total", "= 143 mg" in pg.inner_text("#pick-a") and "1.19 ml" in pg.inner_text("#total") and "R glute" in pg.inner_text("#total"))
    for bad in ("", "0", "abc", "1.2.3", "5ml", "-1"):
        pg.fill("#amt-a", bad); pg.click("#save"); check(f"amount {bad!r}: refused", "number above 0" in msg() and not new())
    pg.fill("#amt-a", "0,8"); pg.screenshot(path=str(out / "form.png")); pg.click("#save"); synced()
    k = new(); d = db()[k[0]]
    check("one row saved, comma read as a dot", len(k) == 1 and d["site"] == "r-glute" and [i["amt"] for i in d["items"]] == [0.8, 0.476] and d["items"][0]["strength"] == 200)
    check("saved time is now", abs((datetime.datetime.now(datetime.timezone.utc) - datetime.datetime.fromisoformat(d["at"].replace("Z", "+00:00"))).total_seconds()) < 60)
    check("form is empty again, site now 'today'", pg.locator(".item input").count() == 0 and "today" in pg.inner_text("#site-r-glute"))
    pg.click("#save"); check("second tap on Save adds nothing", len(new()) == 1)

    # Correct an entry, then delete it.
    pg.click(f".row[data-id='{k[0]}']"); pg.fill("#amt-a", "0.75"); pg.click("#save"); synced()
    check("a correction changes the same row and keeps the moment", len(new()) == 1 and db()[k[0]]["items"][0]["amt"] == 0.75 and db()[k[0]]["at"] == d["at"])
    pg.click(f".row[data-id='{k[0]}']"); pg.click("#del"); check("delete needs a second tap", "deleted" not in db()[k[0]])
    pg.click("#del"); synced(); check("deleted entry is gone from history", db()[k[0]] == {"deleted": True} and pg.locator(f".row[data-id='{k[0]}']").count() == 0)

    # Another time; the future is refused.
    pg.click("#kind-tab"); check("tablets have no site", pg.locator(".site").count() == 0)
    pg.click("#pick-t"); pg.click("text=Change time"); pg.fill("#when", past(-1)); pg.click("#save"); check("future time: refused", "future" in msg())
    pg.fill("#when", past(3, "21:05")); pg.click("#save"); synced()
    t = [db()[x] for x in new() if x != k[0]][0]
    check("tablet saved at the picked time", t["local"] == past(3, "21:05") and t["site"] is None and t["items"][0]["amt"] == 5)

    # IU items point at belly sites and give no mg.
    pg.click("#kind-inj"); pg.click("#pick-c"); check("IU total", "3 IU" in pg.inner_text("#total")); pg.click("#pick-c")

    # Items: add one with a hostile name, change a strength (old entries keep theirs), remove one (history stays).
    pg.click("#add-item"); pg.fill("#it-name", "<img src=x onerror=window.bad=1>"); pg.click("#it-save"); check("ml item needs a strength", pg.locator("#it-save").count() == 1)
    pg.fill("#it-strength", "300"); pg.click("#it-save"); synced()
    check("item added, name shown as text", len(db()["items"]["list"]) == 5 and pg.evaluate("window.bad===undefined&&!document.querySelector('img')"))
    pg.click("[aria-label='Edit Item A']"); pg.fill("#it-strength", "250"); pg.click("#it-save"); synced()
    pg.click(".row[data-id='e-1']"); check("an old entry keeps its strength", "200 mg/ml" in pg.inner_text("#pick-a")); pg.click("text=Cancel")
    pg.click("#pick-a"); check("a new entry uses the new strength", "250 mg/ml" in pg.inner_text("#pick-a")); pg.click("#pick-a")
    pg.click("[aria-label='Edit Item B']"); pg.click("text=Remove from the list"); synced()
    check("removed item is not offered", pg.locator("#pick-b").count() == 0 and "Item B" in pg.inner_text(".row[data-id='e-1']"))
    pg.click(".row[data-id='e-1']"); check("an old entry still shows its removed item", pg.input_value("#amt-b") == "0.476"); pg.click("text=Cancel")

    # No signal: kept on the phone, also after the app is closed, then sent.
    pg.evaluate("OFFLINE=true"); n = len(new()); pg.click("#site-l-quad"); pg.click("#pick-a"); pg.click("#save")
    pg.wait_for_function("document.getElementById('note').textContent.includes('Saved on this phone')")
    check("offline entry shows, is not online", len(new()) == n and "L quad" in pg.inner_text("#history"))
    pg.reload(); pg.wait_for_selector("#save"); synced()
    check("offline entry goes online after a restart", any(v.get("site") == "l-quad" for v in db().values()) and pg.evaluate("localStorage.getItem('doses-pending')") == "{}")

    # A load that ends during typing leaves the open box alone.
    pg.click("#pick-a"); pg.evaluate("window.bx=document.getElementById('amt-a');bx.focus();document.dispatchEvent(new Event('visibilitychange'))"); pg.wait_for_timeout(200)
    check("a load keeps the open box", pg.evaluate("document.activeElement===bx&&bx.isConnected"))
    cx.close()

    # Reminders: the plan the page posts to the iPhone app, at a fixed time (Malta).
    def reminders(now, items, extra):
        cx = b.new_context(viewport={"width": 375, "height": 800}, timezone_id="Europe/Malta", color_scheme="dark")
        cx.clock.set_fixed_time(now)
        cx.add_init_script("window.PLANS=[];window.webkit={messageHandlers:{doses:{postMessage:function(m){PLANS.push(m.plan)}}}}")
        rows = {"items": {"list": items}}; rows.update(extra)
        return cx, page(cx, rows)

    def dose(local, *ids):
        at = datetime.datetime.fromisoformat(local + "+01:00").astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
        return {"at": at, "local": local, "kind": "inj", "site": "l-quad", "items": [dict(A, id=i, name=i.upper(), amt=1) for i in ids]}

    def item(i, every, time, start, **k):
        return dict(A, id=i, name=i.upper(), kind="inj", amt=1, remind={"every": every, "time": time, "from": start, "set": "2026-12-24T17:00:00.000Z"}, **k)

    due = lambda pg, i: [x["id"] for x in pg.evaluate("PLANS[PLANS.length-1]") if i in x["items"]][:2]
    two = [item("p", 2, "13:30", "2026-12-25"), item("q", 2, "13:30", "2026-12-25"), item("n", 1, "22:30", "2026-12-24"), item("x", 1, "09:00", "2026-12-24", hidden=True)]
    for name, now, extra, i, want in (
        ("first day holds", "2026-12-24T18:00:00+01:00", {"e-1": dose("2026-12-23T15:35", "p")}, "p", ["2026-12-25T13:30", "2026-12-27T13:30"]),
        ("not logged: stays due", "2026-12-26T10:00:00+01:00", {}, "p", ["2026-12-25T13:30", "2026-12-27T13:30"]),
        ("not logged for long: only the newest is due", "2026-12-27T14:00:00+01:00", {}, "p", ["2026-12-27T13:30", "2026-12-29T13:30"]),
        ("logged before its time: does not ring", "2026-12-25T09:00:00+01:00", {"e-1": dose("2026-12-25T08:50", "p")}, "p", ["2026-12-27T13:30", "2026-12-29T13:30"]),
        ("a late dose moves the next one", "2026-12-26T19:00:00+01:00", {"e-1": dose("2026-12-26T18:00", "p")}, "p", ["2026-12-28T13:30", "2026-12-30T13:30"]),
        ("the item that was not logged stays due", "2026-12-25T15:00:00+01:00", {"e-1": dose("2026-12-25T14:00", "p")}, "q", ["2026-12-25T13:30", "2026-12-27T13:30"]),
        ("a dose after midnight counts for the evening before", "2026-12-25T09:00:00+01:00", {"e-1": dose("2026-12-25T00:30", "n")}, "n", ["2026-12-25T22:30", "2026-12-26T22:30"]),
        ("a dose at 04:24 counts for the evening before", "2026-12-25T09:00:00+01:00", {"e-1": dose("2026-12-25T04:24", "n")}, "n", ["2026-12-25T22:30", "2026-12-26T22:30"]),
        ("an evening dose taken early in the afternoon counts for that day", "2026-12-25T15:00:00+01:00", {"e-1": dose("2026-12-25T14:00", "n")}, "n", ["2026-12-26T22:30", "2026-12-27T22:30"]),
        ("a midday dose taken at 05:00 counts for that day", "2026-12-25T09:00:00+01:00", {"e-1": dose("2026-12-25T05:00", "p")}, "p", ["2026-12-27T13:30", "2026-12-29T13:30"]),
        ("a deleted dose is due again", "2026-12-25T15:00:00+01:00", {"e-1": {"deleted": True}}, "p", ["2026-12-25T13:30", "2026-12-27T13:30"]),
        ("a skip counts as done", "2026-12-25T15:00:00+01:00", {"skips": {"days": {"p": "2026-12-25"}}}, "p", ["2026-12-27T13:30", "2026-12-29T13:30"]),
        ("a removed item never rings", "2026-12-25T15:00:00+01:00", {}, "x", []),
    ):
        cx, pg = reminders(now, two, extra); got = due(pg, i); check("reminder: " + name, got == want, "" if got == want else str(got)); cx.close()

    k = item("k", 1, "08:00", "2026-12-27"); k["remind"].update(until="2027-01-08", second={"time": "14:00", "from": "2026-12-29"})
    every = lambda pg: [x["id"] for x in pg.evaluate("PLANS[PLANS.length-1]")]
    for name, now, extra, want in (
        ("once a day before the second time starts", "2026-12-27T07:00:00+01:00", {}, ["2026-12-27T08:00", "2026-12-28T08:00", "2026-12-29T08:00", "2026-12-29T14:00"]),
        ("one dose leaves the second ring", "2026-12-29T09:00:00+01:00", {"e-1": dose("2026-12-29T08:05", "k")}, ["2026-12-29T14:00", "2026-12-30T08:00", "2026-12-30T14:00", "2026-12-31T08:00"]),
        ("two doses end the day", "2026-12-29T15:00:00+01:00", {"e-1": dose("2026-12-29T08:05", "k"), "e-2": dose("2026-12-29T14:05", "k")}, ["2026-12-30T08:00", "2026-12-30T14:00", "2026-12-31T08:00", "2026-12-31T14:00"]),
        ("the last day", "2027-01-08T07:00:00+01:00", {"e-1": dose("2027-01-07T08:05", "k"), "e-2": dose("2027-01-07T14:05", "k")}, ["2027-01-08T08:00", "2027-01-08T14:00"]),
        ("off after the last day", "2027-01-09T09:00:00+01:00", {"e-1": dose("2027-01-08T08:05", "k"), "e-2": dose("2027-01-08T14:05", "k")}, []),
    ):
        cx, pg = reminders(now, [k], extra); got = every(pg)[:4]; check("reminder: " + name, got == want, "" if got == want else str(got)); cx.close()

    # The reminder names the next site: used longest ago, belly for IU items, no site for a tablet or with 1 used site.
    at = lambda local, site, *ids: dict(dose(local, *ids), site=site)
    used = {"e-1": at("2026-12-23T15:35", "r-quad", "p"), "e-2": at("2026-12-25T15:00", "l-glute", "p", "q"), "e-3": at("2026-12-27T14:55", "r-glute", "p", "q"),
            "e-4": at("2026-12-27T03:09", "l-belly", "u"), "e-5": at("2026-12-27T22:58", "r-belly", "u")}
    iu = item("u", 1, "22:30", "2026-12-24", unit="IU"); tab = item("t", 2, "13:30", "2026-12-25"); tab["kind"] = "tab"
    texts = lambda pg: {x["id"]: x["text"] for x in pg.evaluate("PLANS[PLANS.length-1]")}
    cx, pg = reminders("2026-12-27T23:05:00+01:00", two[:2] + [iu, tab], used); got = texts(pg)
    check("reminder names the next site, and later ones move on", [got.get(d + "T13:30") for d in ("2026-12-29", "2026-12-31", "2027-01-02", "2027-01-04")]
          == ["P + Q in L quad, T", "P + Q in R quad, T", "P + Q in L glute, T", "P + Q in R glute, T"], str(got))
    check("belly sites take turns, also when both were used today", [got.get(d + "T22:30") for d in ("2026-12-28", "2026-12-29", "2026-12-30")] == ["U in L belly", "U in R belly", "U in L belly"], str(got))
    log = lambda pg, *ids: pg.evaluate("o=>{dosesNative(o);return [...document.querySelectorAll('.site[aria-pressed=true]')].map(b=>b.id)}", {"allowed": True, "waiting": 4, "events": [], "skips": [], "log": list(ids)})
    got = log(pg, "p", "q", "t"); check("Log it selects the site the reminder names", got == ["site-l-quad"], str(got)); pg.click("#kind-tab"); pg.click("#kind-inj")
    got = log(pg, "u"); check("Log it selects the belly site for an IU item", got == ["site-l-belly"], str(got)); pg.click("#kind-tab"); pg.click("#kind-inj")
    pg.click("#site-r-glute"); got = log(pg, "p", "q"); check("Log it keeps a form already started", got == ["site-r-glute"], str(got)); pg.click("#site-r-glute")
    pg.click("#pick-u"); check("the form marks the same site", "next" in pg.inner_text("#site-l-belly") and "next" not in pg.inner_text("#site-r-belly"))
    pg.locator(".sites").screenshot(path=str(out / "site-same-day.png"))
    check("same-day label fits", pg.evaluate("[...document.querySelectorAll('.site')].every(b=>b.scrollWidth<=b.clientWidth&&b.clientHeight<60)")); pg.click("#pick-u")
    pg.click(".row[data-id='e-3']"); pg.click("#site-l-quad"); pg.click("#save"); pg.wait_for_function("document.getElementById('status').textContent==='Saved'")
    got = texts(pg); check("a corrected site changes the later ones", [got.get(d + "T13:30", "").split(",")[0] for d in ("2026-12-29", "2026-12-31", "2027-01-02")] == ["P + Q in R quad", "P + Q in L glute", "P + Q in L quad"], str(got))
    cx.close()
    cx, pg = reminders("2026-12-27T13:00:00+01:00", [two[0], dict(iu, remind=dict(iu["remind"], time="13:30"))], used | {"e-3": {"deleted": True}, "e-5": {"deleted": True}})
    got = texts(pg); check("two kinds at one time name both, one used site names none", got.get("2026-12-27T13:30") == "P in L quad, U", str(got))
    got = log(pg, "p", "u"); check("Log it selects no site when the items need two", got == [], str(got)); cx.close()

    cx, pg = reminders("2026-12-25T13:31:00+01:00", two, {}); synced = lambda: pg.wait_for_function("document.getElementById('status').textContent==='Saved'")
    plan = pg.evaluate("PLANS[PLANS.length-1]"); first = [x for x in plan if x["id"] == "2026-12-25T13:30"][0]
    check("reminder: it says when the next one takes over", first["until"] == "2026-12-27T13:30" and all(x["until"] > x["id"] for x in plan) and "relay" not in first, first["until"])
    check("reminder: two items at one time share one", first["text"] == "P + Q" and first["items"] == ["p", "q"] and [x["id"] for x in plan] == sorted({x["id"] for x in plan}))
    tell = lambda **k: pg.evaluate("o=>dosesNative(o)", dict({"allowed": True, "waiting": 4, "events": [], "skips": [], "log": []}, **k))
    check("Log it opens the form with the items picked", tell(log=["p", "q"]) is True and pg.input_value("#amt-p") == "1" and pg.input_value("#amt-q") == "1")
    pg.click("#site-l-quad"); pg.click("#save"); synced()
    check("saving takes it out of the plan", due(pg, "p")[0] == "2026-12-27T13:30" and due(pg, "q")[0] == "2026-12-27T13:30")
    tell(skips=[{"day": "2026-12-24", "items": ["n"]}]); synced()
    check("Skip is saved and moves to the next one", pg.evaluate("DB.skips.days.n") == "2026-12-24" and due(pg, "n")[0] == "2026-12-25T22:30")
    n = pg.evaluate("PLANS.length"); tell(skips=[{"day": "2026-12-24", "items": ["n"]}]); tell(); synced(); m = pg.evaluate("PLANS.length"); tell()
    check("the same answer again changes nothing", m <= n + 1 and pg.evaluate("PLANS.length") == m)
    tell(allowed=False); check("notifications off: the page says so", "Reminders are off" in pg.inner_text("#items"))
    pg.screenshot(path=str(out / "reminders-list.png"), full_page=True)
    # Set one by hand; other edits keep it.
    pg.click("[aria-label='Edit N']"); pg.select_option("#it-every", "0"); pg.click("#it-save"); synced()
    check("No reminder takes it off", "remind" not in [i for i in pg.evaluate("DB.items.list") if i["id"] == "n"][0] and due(pg, "n") == [])
    pg.click("[aria-label='Edit N']"); pg.select_option("#it-every", "14"); pg.fill("#it-time", "20:15"); pg.fill("#it-from", "2026-12-30")
    pg.locator("#it-save").scroll_into_view_if_needed(); pg.screenshot(path=str(out / "reminders-edit.png")); pg.click("#it-save"); synced()
    check("a reminder set by hand", due(pg, "n") == ["2026-12-30T20:15", "2027-01-13T20:15"] and "Every 2 weeks at 20:15, next Wed 30 Dec" in pg.inner_text("#items"))
    pg.click("[aria-label='Edit N']"); pg.fill("#it-name", "N2"); pg.click("#it-save"); synced()
    check("a new name keeps the reminder", due(pg, "n") == ["2026-12-30T20:15", "2027-01-13T20:15"])
    pg.click("[aria-label='Edit N2']"); pg.fill("#it-from", ""); pg.click("#it-save"); check("no day: refused", "Pick the time" in pg.inner_text("#items"))
    cx.close()

    # More than 1000 rows: all are read.
    cx = b.new_context(viewport={"width": 375, "height": 800})
    many = dict(ROWS); many.update({"e-m%04d" % i: entry(10 + i % 300, "l-quad", [dict(A, amt=1)]) for i in range(1500)})
    pg = page(cx, many); check("reads past 1000 rows", pg.evaluate("Object.keys(JSON.parse(localStorage.getItem('doses-cache'))).length") == len(many)); cx.close()

    # Layout with iPhone safe areas, and the keyboard steps from Workouts.
    for w, h, top, bottom in ((430, 932, 59, 34), (375, 667, 20, 0)):
        for scheme in ("dark", "light"):
            cx = b.new_context(viewport={"width": w, "height": h}, device_scale_factor=2, color_scheme=scheme, has_touch=True, is_mobile=True, user_agent="Mozilla/5.0 (iPhone)")
            pg = cx.new_page(); cx.new_cdp_session(pg).send("Emulation.setSafeAreaInsetsOverride", {"insets": {"top": top, "bottom": bottom}}); pg.close()
            pg = page(cx); cx.new_cdp_session(pg).send("Emulation.setSafeAreaInsetsOverride", {"insets": {"top": top, "bottom": bottom}}); pg.wait_for_timeout(100)
            for s in ("#site-r-glute", "#pick-a", "#pick-b"): pg.tap(s)
            bb = lambda s: pg.locator(s).first.bounding_box()
            bar = bb(".bar"); t = pg.evaluate("()=>{var r=document.createRange();r.selectNodeContents(document.querySelector('.bar h1'));var b=r.getBoundingClientRect();return [b.left,b.right,b.top]}")
            check(f"{w} {scheme} layout", t[0] >= 46 and t[1] <= bb("#status")["x"] and t[2] >= top and bb("#form")["y"] >= bar["y"] + bar["height"]
                  and pg.evaluate("document.documentElement.scrollWidth<=innerWidth&&document.documentElement.scrollHeight<=innerHeight&&document.getElementById('scroll').scrollWidth<=innerWidth"))
            check(f"{w} {scheme} tap targets 44 px", pg.evaluate("[...document.querySelectorAll('#scroll button')].every(b=>b.getBoundingClientRect().height>=44)"))
            check(f"{w} {scheme} site labels fit", pg.evaluate("[...document.querySelectorAll('.site')].every(b=>b.scrollWidth<=b.clientWidth&&b.clientHeight<60)"))
            pg.screenshot(path=str(out / f"{w}-{scheme}.png"))
            if scheme == "dark":
                pg.evaluate("H=>{Object.defineProperty(visualViewport,'height',{value:H,configurable:true});visualViewport.dispatchEvent(new Event('resize'))}", h * .54)
                pg.evaluate("document.getElementById('scroll').scrollTo(0,0)")
                pg.locator("#amt-b").evaluate("e=>document.getElementById('scroll').scrollBy(0,e.getBoundingClientRect().bottom-innerHeight+60)"); pg.wait_for_timeout(50)
                r = bb("#amt-b"); pg.touchscreen.tap(r["x"] + 20, r["y"] + 20); pg.wait_for_timeout(100); r = bb("#amt-b")
                check(f"{w} box clears the keyboard", pg.evaluate("document.activeElement.id") == "amt-b" and r["y"] + r["height"] <= h * .54 and r["y"] >= bar["height"])
                pg.evaluate("document.activeElement.blur()"); pg.wait_for_timeout(50)
                pg.evaluate("document.getElementById('scroll').scrollTo(0,99999)"); pg.wait_for_timeout(50); pg.screenshot(path=str(out / f"{w}-end.png"))
                pg.evaluate("()=>{Object.defineProperty(visualViewport,'offsetTop',{value:56,configurable:true});visualViewport.dispatchEvent(new Event('scroll'))}")
                check(f"{w} bar follows the keyboard slide", bb(".bar")["y"] == 56)
            cx.close()
    check("no page errors", not errs, str(errs) if errs else "")
    b.close()
print(len(fails), "failed")
sys.exit(1 if fails else 0)
