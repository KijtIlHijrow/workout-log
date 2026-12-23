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
    check("most rested muscle is marked, not belly", "next" in pg.inner_text("#site-r-glute") and "next" not in pg.inner_text("#site-l-belly"))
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
