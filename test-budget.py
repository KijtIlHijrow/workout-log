"""Test the Budget page (budget/index.html) and its sums (budget/engine.js) in headless Chrome with a fake sign-in and made-up money.
Nothing goes online. Usage (PC, from this folder): py -3 test-budget.py <screenshot folder>. Exits 1 if a check fails."""
import json, pathlib, sys
from playwright.sync_api import sync_playwright

app = pathlib.Path(__file__).resolve().parent
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
fails = []


def check(name, got, want=True):
    ok = got == want
    print("PASS" if ok else "FAIL", name, "" if ok else f"got {got!r}, want {want!r}")
    if not ok: fails.append(name)


def tx(ref, date, amount, cat, party="Shop", **k):
    return {"ref": ref, "date": date, "dir": "in" if amount > 0 else "out", "amount": abs(amount), "party": party, "info": "", "cat": cat, "cat_user": None, **k}


NOW = "2026-03-10T10:00:00"   # a Tuesday
DOC = {"start": "2026-03-01", "pay": 2000, "payDay": 24, "saving": 200, "living": 900, "invest": 100, "loan": {"monthly": 300, "left": 1000},
       "saved": 500, "fundsBase": 1000, "lastPay": "pay1", "plans": [
           {"id": "car", "name": "Car", "kind": "dated", "amount": 300, "due": "2026-05-10", "filled": 100},
           {"id": "sofa", "name": "Sofa", "kind": "full", "amount": 800, "filled": 50},
           {"id": "home", "name": "Home", "kind": "goal", "amount": 5000, "filled": 0}]}
FEED = {"base": 100, "read_at": "2026-03-10T08:00:00+00:00"}
TXS = [tx("pay1", "2026-02-24", 2000, "pay", "Work"), tx("mv", "2026-02-25", -1000, "move"), tx("loan1", "2026-02-25", -300, "loan", "Lender"),
       tx("shop", "2026-03-02", -60, "Shopping", "Store*1"), tx("back", "2026-03-03", 20, "back", "Friend"), tx("old", "2026-02-20", -40, "Food out", "Cafe")]
# main 100+2000-1000-300-60+20-40 = 720; fund 1000+1000 = 2000; cash 2720
# free = 2720 - 500 saved - 150 in pots - 0 loan (paid) - 100 investment = 1970; payday 24 March, 14 days: 140 a day

STUB = """window.DB=JSON.parse(sessionStorage.getItem('db')||'null')||%s;window.FAIL=false;
window.supabase={createClient:function(){return {auth:{getSession:function(){return Promise.resolve({data:{session:%s}})}},
from:function(t){var f=[],up=null,rg=null,q={select:function(){return q},order:function(){return q},range:function(a,b){rg=[a,b];return q},
 eq:function(k,v){f.push(function(r){return r[k]===v});return q},in:function(k,v){f.push(function(r){return v.indexOf(r[k])>=0});return q},
 update:function(x){up=x;return q},maybeSingle:function(){return q.then(function(r){return r.error?r:{data:r.data[0]||null}})},
 then:function(ok,no){return Promise.resolve().then(function(){if(FAIL)return {error:{message:'offline'}};
  var rows=DB[t].filter(function(r){return f.every(function(g){return g(r)})});
  if(up){rows.forEach(function(r){Object.assign(r,JSON.parse(JSON.stringify(up)))});sessionStorage.setItem('db',JSON.stringify(DB))}
  return {data:JSON.parse(JSON.stringify(rg?rows.slice(rg[0],rg[1]+1):rows))}}).then(ok,no)}};return q}}}};"""


def serve(route):
    path = route.request.url.split("http://t/")[1].split("?")[0]
    f = app / (path + "index.html" if path.endswith("/") else path)
    route.fulfill(path=str(f)) if f.is_file() else route.fulfill(status=404)


with sync_playwright() as p:
    b = p.chromium.launch(channel="chrome"); errs = []

    def page(doc=DOC, txs=TXS, feed=FEED, now=NOW, session="{}", size=(375, 800), scheme="dark"):
        cx = b.new_context(viewport={"width": size[0], "height": size[1]}, color_scheme=scheme, timezone_id="Europe/Malta")
        pg = cx.new_page(); pg.set_default_timeout(5000); pg.clock.set_fixed_time(now); pg.route("http://t/**", serve)
        db = {"budget_state": [{"user_id": "u", "doc": doc, "rev": 3, "feed": feed}] if feed else [], "budget_tx": sorted(txs, key=lambda t: t["date"], reverse=True)}
        pg.route("**/supabase.min.js", lambda r: r.fulfill(body=STUB % (json.dumps(db), session), content_type="text/javascript"))
        pg.on("pageerror", lambda e: errs.append(str(e))); pg.goto("http://t/budget/")
        pg.wait_for_function("!document.getElementById('login').hidden||!/Loading/.test(document.getElementById('main').textContent)")
        return pg
    doc_of = lambda pg: pg.evaluate("DB.budget_state[0].doc")
    text = lambda pg: pg.inner_text("#main")
    plan = lambda d, i: next(x for x in d["plans"] if x["id"] == i)
    go = lambda pg, t: pg.click(f"[data-tab='{t}']")
    def save(pg): pg.click("#save"); pg.wait_for_function("!document.getElementById('form')||document.getElementById('formMsg').textContent")

    # ---- the sums ----
    pg = page(); view = lambda d=DOC, t=TXS, day="2026-03-10": pg.evaluate("([d,f,t,x])=>Budget.view(d,f,t,x)", [d, FEED, t, day])
    v = view()
    check("balances: main and fund", [v["main"], v["funds"], v["cash"]], [720, 2000, 2720])
    check("free money and the daily number", [v["free"], v["daily"], v["daysLeft"], v["nextPay"]], [1970, 140, 14, "2026-03-24"])
    check("loan paid this month, investment still to pay", [v["loanDue"], v["investDue"]], [0, 100])
    check("spent since payday, after money back; older payments left out", v["spent"], 40)
    check("a payday on a Sunday moves to Friday", pg.evaluate("Budget.nextPayday('2026-04-24',24)"), "2026-05-22")
    check("pay that came early still points at next month", pg.evaluate("Budget.nextPayday('2026-12-21',24)"), "2027-01-22")
    trip = {**DOC, "plans": [{"id": "t", "name": "Trip", "kind": "dated", "amount": 200, "due": "2026-03-02", "filled": 200, "from": "2026-03-02", "to": "2026-03-04"}]}
    w = view(trip)
    check("a payment in a trip comes from its pot, not from daily life", [w["pots"][0]["pot"], w["spent"], w["free"]], [140, -20, 1980])
    over = {**trip, "plans": [{**trip["plans"][0], "filled": 50}]}
    check("a pot never goes below zero", view(over)["pots"][0]["pot"], 0)
    check("no new pay: nothing is shared out", pg.evaluate("([d,f,t])=>Budget.payday(d,f,t,'2026-03-10')", [DOC, FEED, TXS]), None)
    paid = TXS + [tx("pay2", "2026-03-24", 2000, "pay", "Work")]
    d = pg.evaluate("([d,f,t])=>Budget.payday(d,f,t,'2026-03-24')", [DOC, FEED, paid])
    # cash 4720 - 500 - 150 = 4070; dues 300+100, saving 200, car (300-100)/2 paydays = 100, living 900, sofa takes its last 750
    check("payday: saving locked, pots filled", [d["saved"], plan(d, "car")["filled"], plan(d, "sofa")["filled"], d["lastPay"]], [700, 200, 800, "pay2"])
    check("payday runs once", pg.evaluate("([d,f,t])=>Budget.payday(d,f,t,'2026-03-25')", [d, FEED, paid]), None)
    two = paid + [tx("pay3", "2026-04-24", 2000, "pay", "Work")]
    check("two pays missed: both savings locked", pg.evaluate("([d,f,t])=>Budget.payday(d,f,t,'2026-04-24')", [DOC, FEED, two])["saved"], 900)
    a = pg.evaluate("Budget.allocate(700,{date:'2026-03-24',payDay:24,dues:400,saving:200,living:900,plans:[{id:'c',kind:'dated',due:'2026-04-01',amount:300,filled:0}]})")
    check("too little money: dues and saving first, and it says how much is missing", [a["dues"], a["saving"], a["adds"]["c"], a["living"], a["short"]], [400, 200, 100, 0, 1100])
    f = pg.evaluate("([d,v])=>Budget.forecast(d,v,6)", [DOC, v])
    check("forecast: month by month", [m["left"] for m in f["months"]], [400, 400, 500, 700, 800, 800])
    check("forecast: when the sofa can be bought", f["ready"]["sofa"], "2026-04-24")
    check("forecast: the last loan payment", [f["loanEnds"], [m["loan"] for m in f["months"]]], ["2026-06-24", [300, 300, 300, 100, 0, 0]])

    # ---- the page ----
    check("today: the daily number", pg.inner_text("#daily"), "€140")
    check("today: days to payday", "€1,970 left, 14 days to payday" in text(pg))
    pg.screenshot(path=str(out / "today.png"))
    go(pg, "pots"); check("pots: all three", [x in text(pg) for x in ("Full in Apr 2026", "Fills up by 10 May 2026", "more months at €200")], [True] * 3); pg.screenshot(path=str(out / "pots.png"))
    go(pg, "months"); check("months: headline", "None of the next 6 months is short" in text(pg)); pg.screenshot(path=str(out / "months.png"))
    go(pg, "spending"); check("spending: savings moves are not payments", pg.locator("[data-tx='mv']").count(), 0); pg.screenshot(path=str(out / "spending.png"))
    check("nothing scrolls sideways", pg.evaluate("document.getElementById('scroll').scrollWidth<=document.getElementById('scroll').clientWidth"))

    pg.click("[data-tx='shop']"); pg.click("[data-pick=cat] [value='plan:sofa']"); save(pg)
    check("a payment moved to a pot is saved", pg.evaluate("DB.budget_tx.find(t=>t.ref==='shop').cat_user"), "plan:sofa")
    check("and it leaves the spending", "Shopping" in pg.inner_text("#main section >> nth=0"), False)
    # that payment used up the 50 in the sofa pot: free 2020

    go(pg, "pots"); pg.click("#add"); pg.click("#save"); pg.wait_for_function("document.getElementById('formMsg').textContent"); check("a plan needs a name", "Name" in pg.inner_text("#formMsg"))
    pg.fill("#f-name", "Gift <b>"); pg.fill("#f-amount", "1,250.50"); save(pg); check("a dated plan needs a date", "date" in pg.inner_text("#formMsg"))
    pg.fill("#f-due", "2026-03-20"); save(pg); new = doc_of(pg)["plans"][-1]
    check("a plan due before payday is filled at once from free money", [new["amount"], new["filled"], new["due"]], [1250.5, 1250.5, "2026-03-20"])
    check("names are text, never code", "Gift <b>" in text(pg))
    go(pg, "today"); check("and the daily number drops", pg.inner_text("#daily"), "€54")
    go(pg, "months"); check("months: a plan due before payday is listed too", "20 Mar" in text(pg))
    go(pg, "pots"); pg.click("[data-plan=home]"); pg.click("[data-pick=first] [value=yes]"); save(pg)
    check("a pot can be put first", [[x["id"] for x in doc_of(pg)["plans"]][0], len(doc_of(pg)["plans"]), "first" in doc_of(pg)["plans"][0]], ["home", 4, False])
    go(pg, "pots"); pg.click(f"[data-plan='{new['id']}']"); pg.click("#remove"); pg.wait_for_selector("#add"); go(pg, "today")
    check("removing it gives the money back", pg.inner_text("#daily"), "€144")

    pg.click("#gear"); check("settings show today's numbers", [pg.input_value("#f-funds"), pg.input_value("#f-loanLeft")], ["2000", "1000"])
    pg.fill("#f-funds", "2100"); save(pg); check("a corrected fund balance counts from now", "€2,820" in text(pg))
    pg.click("#gear"); pg.fill("#f-saving", "lots"); save(pg); check("a wrong amount is refused", "Save each month" in pg.inner_text("#formMsg")); pg.screenshot(path=str(out / "settings.png"))
    pg.fill("#f-saving", "250"); pg.evaluate("DB.budget_state[0].rev++"); save(pg)
    check("a change made somewhere else is never overwritten", ["somewhere else" in pg.inner_text("#formMsg"), doc_of(pg)["saving"]], [True, 200])
    pg.click("#close"); pg.wait_for_selector("#daily"); pg.wait_for_timeout(200); pg.evaluate("window.FAIL=true"); pg.click("#gear"); save(pg); check("offline: the form stays open and says so", pg.locator("#form").count(), 1)

    pg = page(txs=paid, now="2026-03-24T10:00:00"); check("opening the app on payday fills the pots", doc_of(pg)["saved"], 700)
    # cash 4720 - 700 - 200 car - 800 sofa - 300 loan - 100 investment = 2620, over 31 days
    check("and the new month starts", pg.inner_text("#daily"), "€84")
    pg.reload(); pg.wait_for_selector("#daily"); check("a second open changes nothing", doc_of(pg)["saved"], 700)

    setup = {"pay": 2000, "payDay": 24, "saving": 200, "living": 900, "invest": 100, "loan": {"monthly": 300, "left": 1000}, "plans": [{"id": "x", "name": "Visit", "kind": "dated", "amount": 310, "due": "2026-03-19", "filled": 0}]}
    pg = page(doc=None, feed={**FEED, "setup": setup}); check("first open: set up, with no way round it", [pg.inner_text("#title"), pg.is_visible("#close")], ["Set up your budget", False])
    pg.screenshot(path=str(out / "setup.png")); save(pg); check("the two amounts only he knows are asked", "Savings fund" in pg.inner_text("#formMsg"))
    pg.fill("#f-funds", "2000"); pg.fill("#f-saved", "1,000"); save(pg); s = doc_of(pg)
    # 720 + 2000 - 1000 - 310 - 100 = 1310 over 14 days
    check("after set-up: urgent pot full, daily number right", [plan(s, "x")["filled"], s["saved"], pg.inner_text("#daily")], [310, 1000, "€93"])
    check("an old pay is not shared out again", s["lastPay"], "pay1")

    subs = TXS + [tx("s1", "2026-01-15", -10, "Subscriptions", "Tunes"), tx("s2", "2026-02-15", -10, "Subscriptions", "Tunes")]
    pg = page(txs=subs); go(pg, "bills"); check("bills: one found by itself is marked New", [pg.locator("[data-bill]").count(), "New" in text(pg), "a month" in text(pg)], [1, True, True])
    pg.screenshot(path=str(out / "bills.png")); pg.click("[data-bill=tunes]"); pg.fill("#f-name", "Music"); save(pg)
    check("bills: a new name keeps it automatic", doc_of(pg)["bills"], [{"id": "tunes", "name": "Music"}])
    check("bills: and it is no longer new", ["Music" in text(pg), "New" in text(pg)], [True, False])
    pg.click("#addBill"); pg.fill("#f-name", "Gym"); pg.fill("#f-amount", "90"); pg.click("[data-pick=every] [value='3m']"); pg.fill("#f-next", "2026-03-20"); save(pg)
    check("bills: a typed one due before payday is held in full", "Put aside €90 of €90" in text(pg))
    go(pg, "today"); check("bills: safe to spend drops by both", ["€1,850 left" in text(pg), "2 bills due before payday" in text(pg)], [True, True])
    go(pg, "bills"); pg.click("[data-bill=tunes]"); pg.click("#remove"); pg.wait_for_selector("#addBill"); check("bills: a removed one stays away", pg.locator("[data-bill=tunes]").count(), 0)
    check("five tabs fit", pg.evaluate("[...document.querySelectorAll('#tabs button')].every(b=>b.scrollWidth<=b.clientWidth)"))

    poor = {**DOC, "fundsBase": -1000}; pg = page(doc=poor); check("not enough money: 0 a day and the gap", [pg.inner_text("#daily"), "€30 short until payday" in text(pg)], ["€0", True])
    pg = page(feed={**FEED, "read_at": "2026-03-07T08:00:00+00:00", "missed": True}); check("old bank data is said", ["last read 7 Mar" in text(pg), "can be wrong" in text(pg)], [True, True])
    pg = page(feed=None); check("no bank data yet", "No bank data yet" in text(pg))
    pg = page(session="null"); check("signed out: the sign-in form", pg.is_visible("#login"))
    many = TXS + [tx(f"n{i}", "2026-01-05", -1, "Other") for i in range(1500)]
    pg = page(txs=many); check("more than 1,000 payments all count", "Main −€780" in text(pg))
    pg = page(size=(1280, 900), scheme="light"); pg.screenshot(path=str(out / "desktop.png"))
    check("no script errors", errs, [])
    b.close()
print(f"{len(fails)} failed" if fails else "All passed"); sys.exit(bool(fails))
