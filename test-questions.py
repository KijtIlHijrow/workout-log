"""Test the Questions page (questions/index.html) in headless Chrome with a fake sign-in, a fake online table and made-up pages,
and the page reader in questions.py. Nothing goes online.
Usage (PC, from this folder): py -3 test-questions.py <screenshot folder>. Exits 1 if a check fails."""
import contextlib, importlib.util, io, json, pathlib, sys, tempfile
from playwright.sync_api import sync_playwright

app = pathlib.Path(__file__).resolve().parent
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
fails = []


def check(name, ok, extra=""):
    print("PASS" if ok else "FAIL", name, extra)
    if not ok: fails.append(name)


# ---- the page reader ----
spec = importlib.util.spec_from_file_location("questions_tool", app / "questions.py")
tool = importlib.util.module_from_spec(spec); spec.loader.exec_module(tool)
SOURCE = """<script>
const MEETING = {
  id: 'test-call', title: 'Test call', meta: 'Fri 1 Jan, 10:00',
  links: [{ label: 'Map', note: 'It\\'s near', url: 'https://example.com/map' }, { label: 'Sketch', url: 'sketch.jpg' }],
  sections: [
    { heading: 'First', view: 'Our view.', questions: [
      { text: 'Is the first thing right?', short: 'First thing', why: 'It matters.', info: ['More on it.'],
        links: [{ label: 'Proof', url: 'https://example.com/p' }],
        answers: [{ label: 'Yes', say: 'Then say this.' }, { label: 'No' }, { label: 'Unknown' }] },
      'A plain question?',
      { text: 'A question with a much longer text, so that its line in the list has to wrap on a small phone?', answers: [{ label: 'A longer answer label' }, { label: 'No' }] }
    ] },
    { heading: 'Second', questions: ['<img src=x onerror=window.bad=1>'] }
  ]
};
</script>"""


def refused(m):
    try: tool.clean(m)
    except SystemExit as e: return str(e)
    return ""


with tempfile.TemporaryDirectory() as tmp:
    f = pathlib.Path(tmp) / "page.html"; f.write_text(SOURCE, encoding="utf-8")
    meeting = tool.read_source(str(f))
PAGE, dropped = tool.clean(meeting)
PAGE["created"] = "2026-01-02T00:00:00Z"
IDS = list(tool.ids(PAGE))
check("reader: 4 questions, plain ones get Asked and Skip", len(IDS) == 4 and [a["label"] for a in PAGE["sections"][0]["questions"][1]["answers"]] == ["Asked", "Skip"])
check("reader: a link the phone cannot open is reported", [l["label"] for l in PAGE["links"]] == ["Map"] and "sketch.jpg" in dropped[0])
check("reader: two equal questions are refused", "same" in refused({"title": "x", "sections": [{"heading": "h", "questions": ["Same?", "Same?"]}]}))
check("reader: an unknown card part is refused", "cash" in refused({"title": "x", "sections": [{"heading": "h", "questions": [{"text": "q", "cash": {}}]}]}))
said = io.StringIO()
with contextlib.redirect_stdout(said): tool.report("test-call", PAGE, {IDS[0]: {"label": "Yes"}, IDS[1]: {"other": "typed"}})
check("reader: report shows answers, typed text and what is open", all(t in said.getvalue() for t in ("2 of 4", "right? → Yes", "question? → typed", "Open: A question with")))

# ---- the phone page ----
OLD = {"title": "Older page", "meta": "", "created": "2025-12-01T00:00:00Z", "links": [], "sections": [{"heading": "H", "view": "", "questions": [{"id": "q", "text": "Only one?", "answers": [{"label": "Yes"}], "links": []}]}]}
ROWS = {"p-test-call": PAGE, "p-older": OLD, "a-older": {"ans": {"q": {"label": "Yes"}}}, "p-gone": {"deleted": True}}
# window.DB is the online table, kept over a reload in sessionStorage. window.OFFLINE makes every call fail.
STUB = """window.DB=JSON.parse(sessionStorage.getItem('db')||'null')||%s;window.OFFLINE=false;window.supabase={createClient:function(){return {
auth:{getSession:function(){return new Promise(function(ok){setTimeout(function(){ok(%s)},%d)})}},
from:function(t){if(t!=='questions')throw Error(t);var q={select:function(){return q},order:function(){return q},
 range:function(a,b){return Promise.resolve(OFFLINE?{error:{}}:{data:Object.keys(DB).sort().slice(a,Math.min(b+1,a+1000)).map(function(k){return {id:k,data:JSON.parse(JSON.stringify(DB[k]))}})})},
 upsert:function(r){if(OFFLINE)return Promise.resolve({error:{}});DB[r.id]=JSON.parse(JSON.stringify(r.data));sessionStorage.setItem('db',JSON.stringify(DB));return Promise.resolve({})}};return q}}}};"""
SIGNED_IN, SIGNED_OUT = "{data:{session:{}}}", "{data:{session:null}}"
WEAK = "{data:{session:null},error:{name:'AuthRetryableFetchError'}}"


def serve(route):
    path = route.request.url.split("http://t/")[1].split("?")[0]
    f = app / (path + "index.html" if path.endswith("/") else path)
    route.fulfill(path=str(f)) if f.is_file() else route.fulfill(status=404)


with sync_playwright() as p:
    b = p.chromium.launch(channel="chrome")
    errs = []

    def stub(pg, session=SIGNED_IN, wait=0, rows=ROWS):
        pg.unroute("**/supabase.min.js")
        pg.route("**/supabase.min.js", lambda r: r.fulfill(body=STUB % (json.dumps(rows), session, wait), content_type="text/javascript"))

    def page(ctx, rows=ROWS, url="http://t/questions/"):
        pg = ctx.new_page(); pg.route("http://t/**", serve); stub(pg, rows=rows)
        pg.on("pageerror", lambda e: errs.append(str(e)))
        pg.goto(url); pg.wait_for_function("localStorage.getItem('questions-cache')")
        return pg

    cx = b.new_context(viewport={"width": 375, "height": 800}, color_scheme="dark")
    pg = page(cx)
    saved = lambda: pg.evaluate("(DB['a-test-call']||{ans:{}}).ans")
    synced = lambda: pg.wait_for_function("localStorage.getItem('questions-pending')==='{}'")
    q = lambda: pg.inner_text("#card .q")
    tap = lambda label: pg.locator(f"#card .ans button:text-is('{label}')").click()

    check("list: newest first, removed page not shown", pg.eval_on_selector_all(".page", "e=>e.map(x=>x.dataset.slug)") == ["test-call", "older"])
    check("list: progress", "0 of 4" in pg.inner_text(".page >> nth=0") and "All answered" in pg.inner_text(".page >> nth=1"))
    pg.click(".page >> nth=0"); pg.wait_for_selector("#card")
    check("opens on the first question, with its reason", q() == "Is the first thing right?" and "It matters." in pg.inner_text("#card"))
    check("title and count in the bar", pg.inner_text("#title") == "Test call" and pg.inner_text("#count") == "0 of 4")
    check("list line uses the short text", "First thing" in pg.inner_text(f".li[data-q='{IDS[0]}']"))
    check("page text is text, never code", pg.evaluate("window.bad===undefined&&!document.querySelector('img')"))
    check("no Copy button before the first answer", pg.locator("#copy").count() == 0)
    pg.screenshot(path=str(out / "first.png"))

    tap("Yes"); synced()
    check("an answer is saved and opens the next question", saved() == {IDS[0]: {"label": "Yes"}} and q() == "A plain question?")
    check("the line to say shows first on the next card", "Then say this." in pg.inner_text(".say"))
    check("the list shows the answer", "✓" in pg.inner_text(f".li[data-q='{IDS[0]}']") and "Yes" in pg.inner_text(f".li[data-q='{IDS[0]}'] em"))
    check("the page row is never written by the phone", pg.evaluate("JSON.stringify(DB['p-test-call'])") == json.dumps(PAGE, separators=(",", ":"), ensure_ascii=False))

    pg.click(f".li[data-q='{IDS[2]}']"); check("a tap on a line opens that question", q().startswith("A question with") and pg.locator(".say").count() == 0)
    tap("No"); check("after the third, the fourth opens", q().startswith("<img"))
    tap("Asked"); check("then it goes back to the one left open", q() == "A plain question?")
    pg.click("#other-open"); check("Other: the box has the focus", pg.evaluate("document.activeElement.id") == "other")
    check("Other: Save is a filled button", pg.evaluate("getComputedStyle(document.getElementById('save')).backgroundColor") == "rgb(138, 176, 255)")
    pg.click("#save"); check("Other: empty text is not saved", len(saved()) == 3 and pg.locator("#other").count() == 1)
    pg.fill("#other", "  Two of them <b>, he said  "); pg.evaluate("document.dispatchEvent(new Event('visibilitychange'))"); pg.wait_for_timeout(150)
    check("a load leaves the open box alone", pg.input_value("#other").strip().startswith("Two of them"))
    pg.click("#save"); synced()
    check("Other: typed text saved, trimmed", saved()[IDS[1]] == {"other": "Two of them <b>, he said"})
    check("all answered", q() == "All answered." and pg.inner_text("#count") == "4 of 4")
    pg.evaluate("Object.defineProperty(navigator,'clipboard',{value:{writeText:t=>{window.copied=t;return Promise.resolve()}},configurable:true})"); pg.click("#copy")
    check("copy: title and every answer", pg.evaluate("copied").split("\n") == ["Test call", "Is the first thing right? → Yes", "A plain question? → Two of them <b>, he said", PAGE["sections"][0]["questions"][2]["text"] + " → No", "<img src=x onerror=window.bad=1> → Asked"])

    pg.click(f".li[data-q='{IDS[0]}']"); tap("Unknown"); synced()
    check("a changed answer stays on its question", saved()[IDS[0]] == {"label": "Unknown"} and q() == "Is the first thing right?")
    tap("Unknown"); synced(); check("a second tap clears it", IDS[0] not in saved() and pg.inner_text("#count") == "3 of 4")
    pg.click(f".li[data-q='{IDS[1]}']"); pg.click("#clear"); synced(); check("typed text can be cleared", IDS[1] not in saved())
    check("links: https only, open outside", pg.eval_on_selector_all("#main a", "e=>e.map(a=>a.href+a.target)") == ["https://example.com/map_blank"])

    # Claude pushes a new version of the page: answers stay, and the open question stays.
    pg.evaluate("DB['p-test-call'].title='New title';document.dispatchEvent(new Event('visibilitychange'))"); pg.wait_for_function("document.getElementById('title').textContent==='New title'")
    check("a new version of the page keeps the answers and the place", q() == "A plain question?" and pg.inner_text("#count") == "2 of 4")

    # No signal, then a restart.
    pg.evaluate("OFFLINE=true"); tap("Skip"); pg.wait_for_function("document.getElementById('note').textContent.includes('Saved on this phone')")
    check("no signal: the answer shows and is not online", IDS[1] not in saved() and pg.inner_text("#count") == "3 of 4")
    pg.reload(); pg.wait_for_selector("#card"); synced()
    check("it goes online after a restart, on the same page", saved()[IDS[1]] == {"label": "Skip"} and pg.inner_text("#title") == "Test call" and pg.locator("#note").is_hidden())
    pg.click("#back"); pg.wait_for_selector(".page"); check("Back shows all pages", pg.locator(".page").count() == 2 and pg.locator("#back").is_hidden())

    # A weak signal: the saved pages show before the sign-in check ends, and stay when it fails.
    stub(pg, WEAK, 1500); pg.reload(); pg.wait_for_selector(".page", timeout=1000); check("weak signal: pages show at once", True)
    pg.wait_for_timeout(1700); check("weak signal: no sign-in form, pages kept", pg.locator("#login").is_hidden() and pg.locator(".page").count() == 2)

    # The copy that My Apps keeps: the page alone, with no other file.
    pg.unroute("**/supabase.min.js"); pg.route("**/supabase.min.js", lambda r: r.abort()); pg.route("**/config.js", lambda r: r.abort()); pg.route("**/version.txt*", lambda r: r.abort())
    pg.reload(); pg.wait_for_selector(".page"); check("no files but the page: says so", "No signal" in pg.inner_text("#note"))
    pg.click(".page >> nth=0"); pg.click(f".li[data-q='{IDS[0]}']"); tap("No")
    check("no files but the page: an answer is kept", "Saved on this phone" in pg.inner_text("#note") and json.loads(pg.evaluate("localStorage.getItem('questions-pending')"))["a-test-call"]["ans"][IDS[0]] == {"label": "No"})
    pg.unroute("**/config.js"); pg.unroute("**/version.txt*"); stub(pg); pg.evaluate("window.dispatchEvent(new Event('online'))"); pg.wait_for_function("window.DB"); synced()
    check("signal back: it loads again and sends the answer", saved()[IDS[0]] == {"label": "No"})

    # Signed out: the form shows and the saved pages go.
    stub(pg, SIGNED_OUT); pg.reload(); pg.wait_for_selector("#login:visible")
    check("signed out: pages are gone from the phone", pg.locator("#app").is_hidden() and pg.evaluate("localStorage.getItem('questions-cache')") is None)
    cx.close()

    # Layout with iPhone safe areas, and the keyboard.
    for w, h, top, bottom in ((430, 932, 59, 34), (375, 667, 20, 0)):
        for scheme in ("dark", "light"):
            cx = b.new_context(viewport={"width": w, "height": h}, device_scale_factor=2, color_scheme=scheme, has_touch=True, is_mobile=True, user_agent="Mozilla/5.0 (iPhone)")
            pg = page(cx); cx.new_cdp_session(pg).send("Emulation.setSafeAreaInsetsOverride", {"insets": {"top": top, "bottom": bottom}}); pg.wait_for_timeout(100)
            bb = lambda s: pg.locator(s).first.bounding_box()
            fits = "document.documentElement.scrollWidth<=innerWidth&&document.documentElement.scrollHeight<=innerHeight&&document.getElementById('scroll').scrollWidth<=innerWidth"
            big = "[...document.querySelectorAll('#scroll button,#scroll a,#scroll summary,#back')].filter(b=>!b.hidden).every(b=>b.getBoundingClientRect().height>=44)"
            edge = "()=>{var r=document.createRange();r.selectNodeContents(document.getElementById('title'));var b=document.getElementById('title').getBoundingClientRect();return [Math.max(b.left,r.getBoundingClientRect().left),Math.min(b.right,r.getBoundingClientRect().right),b.top]}"
            pg.screenshot(path=str(out / f"{w}-{scheme}-list.png")); t = pg.evaluate(edge)
            check(f"{w} {scheme} list layout", t[0] >= 46 and t[2] >= top and bb(".page")["y"] >= bb(".bar")["y"] + bb(".bar")["height"] and pg.evaluate(fits) and pg.evaluate(big))
            pg.tap(".page >> nth=0"); pg.wait_for_selector("#card"); pg.locator("#card .ans button").first.tap(); t = pg.evaluate(edge)
            check(f"{w} {scheme} page layout", bb("#back")["x"] >= 46 and t[0] >= bb("#back")["x"] + 44 and t[1] <= bb("#count")["x"] and t[2] >= top and bb("#card")["y"] >= bb(".bar")["height"] and pg.evaluate(fits))
            check(f"{w} {scheme} tap targets 44 px", pg.evaluate(big))
            pg.screenshot(path=str(out / f"{w}-{scheme}-page.png"))
            if scheme == "dark":
                pg.tap(f".li[data-q='{IDS[0]}']"); pg.tap("summary"); pg.tap("#other-open")
                pg.evaluate("H=>{Object.defineProperty(visualViewport,'height',{value:H,configurable:true});visualViewport.dispatchEvent(new Event('resize'))}", h * .54); pg.wait_for_timeout(100)
                r, s = bb("#other"), bb("#save")
                check(f"{w} the box clears the keyboard and the bar", r["y"] >= bb(".bar")["height"] and r["y"] + r["height"] <= h * .54, f"box {r['y']:.0f} to {r['y'] + r['height']:.0f}, Save ends {s['y'] + s['height']:.0f}, keyboard {h * .54:.0f}")
                pg.screenshot(path=str(out / f"{w}-other.png"))
                pg.evaluate("()=>{Object.defineProperty(visualViewport,'offsetTop',{value:56,configurable:true});visualViewport.dispatchEvent(new Event('scroll'))}")
                check(f"{w} bar follows the keyboard slide", bb(".bar")["y"] == 56)
            cx.close()
    check("no page errors", not errs, str(errs) if errs else "")
    b.close()
print(len(fails), "failed")
sys.exit(1 if fails else 0)
