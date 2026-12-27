"""Check that Workouts goes to the next empty box by itself after a number is typed.

    py -3 read-log.py > %TEMP%/wl.json
    py -3 test-hop.py %TEMP%/wl.json <screenshot folder>

Same notes as test-ui.py. Today's workout is left out, so the boxes start empty.
"""
import datetime, json, pathlib, sys
from playwright.sync_api import sync_playwright

app = pathlib.Path(__file__).resolve().parent
today = datetime.date.today().isoformat()
rows = [{"id": r["id"], "data": r["data"]} for r in json.load(open(sys.argv[1], encoding="utf-8")) if not r["id"].startswith(today)]
out = pathlib.Path(sys.argv[2] if len(sys.argv) > 2 else "."); out.mkdir(parents=True, exist_ok=True)
stub = """window.supabase={createClient:function(){var q={select:function(){return q},limit:function(){return Promise.resolve({data:ROWS})},upsert:function(){return Promise.resolve({})}};
return {auth:{getSession:function(){return Promise.resolve({data:{session:{}}})}},from:function(){return q}}}};""".replace("ROWS", json.dumps(rows))


def serve(route):
    f = app / (route.request.url.split("http://t/")[1].split("?")[0] or "index.html")
    route.fulfill(path=str(f)) if f.is_file() else route.fulfill(status=404)


with sync_playwright() as p:
    b = p.chromium.launch(channel="chrome")
    errs = []
    for w, h, top in ((430, 932, 59), (375, 667, 20)):
        # Next box by itself (26 Dec 2026): 1 s after the last digit, the next empty box opens above the keyboard.
        cx = b.new_context(viewport={"width": w, "height": h}, has_touch=True, is_mobile=True, user_agent="Mozilla/5.0 (iPhone)")
        pg6 = cx.new_page()
        pg6.route("**/supabase.min.js", lambda r: r.fulfill(body=stub, content_type="text/javascript")); pg6.route("http://t/**", serve)
        pg6.on("pageerror", lambda e: errs.append(str(e)))
        pg6.goto("http://t/index.html"); pg6.wait_for_timeout(500)
        pg6.evaluate("document.getElementById('day-d1').click()"); pg6.wait_for_timeout(100)
        pg6.evaluate("H=>{Object.defineProperty(visualViewport,'height',{value:H,configurable:true});visualViewport.dispatchEvent(new Event('resize'))}", h * .54)
        at = lambda: pg6.evaluate("document.activeElement.id")
        val = lambda i: pg6.input_value("#" + i)
        def typ(t, wait=1300): pg6.keyboard.type(t, delay=150); pg6.wait_for_timeout(wait)
        A, B = "incline-dumbbell-press", "dumbbell-bench"
        pg6.focus(f"#w-{A}-0"); typ("4", 600); typ("6", 700); stay = at() == f"w-{A}-0"; pg6.wait_for_timeout(600)
        print(w, "hop waits for the last digit:", stay and val(f"w-{A}-0") == "46", "| kg to reps:", at() == f"r-{A}-0")
        typ("8"); print("  reps to next empty box (set 2 kg is copied):", at() == f"r-{A}-1")
        # The tick (a blur with no tap). It keeps the grey number and goes to the next box (27 Dec 2026).
        def tick(): pg6.wait_for_timeout(700); pg6.evaluate("document.activeElement.blur()"); pg6.wait_for_timeout(150)
        ph = lambda i: pg6.get_attribute("#" + i, "placeholder")
        C = "cable-skullcrusher"; went = []
        pg6.focus(f"#w-{C}-0")
        for want in (f"r-{C}-0", f"r-{C}-1", "w-cable-lateral-raise-0"): tick(); went.append(at() == want)
        print("  tick goes kg, reps, next set, next exercise:", went, "| all kept:", all(val(f"{f}-{C}-{i}") == ph(f"{f}-{C}-{i}") for f in "wr" for i in (0, 1)))
        pg6.focus(f"#r-{C}-0"); tick(); print("  tick on an old number only closes:", at() == "")
        pg6.focus(f"#w-{A}-1"); pg6.keyboard.press("Control+a"); pg6.keyboard.press("Backspace"); typ("45."); dot = at() == f"w-{A}-1"; typ("5")
        print("  waits after a point:", dot, "| copied kg can be changed, then hops:", at() == f"r-{A}-1" and val(f"w-{A}-1") == "45.5")
        typ("7"); r = pg6.locator(f"#w-{B}-0").bounding_box(); bar = pg6.locator(".bar").first.bounding_box()
        print("  last set to next exercise:", at() == f"w-{B}-0", "| above keyboard:", r["y"] + r["height"] <= h * .54, "| below bar:", r["y"] >= bar["y"] + bar["height"])
        pg6.focus(f"#w-{A}-0"); pg6.keyboard.press("End"); pg6.keyboard.press("Backspace"); typ("8")
        print("  a correction stays put:", at() == f"w-{A}-0" and val(f"w-{A}-0") == "48")
        pg6.focus(f"#w-{B}-0"); typ("30", 0); pg6.keyboard.press("Backspace"); pg6.wait_for_timeout(1300)
        print("  a delete stays put:", at() == f"w-{B}-0")
        pg6.screenshot(path=str(out / f"hop-{w}.png"))
        cx.close()
    print("page errors:", errs or "none")
    b.close()
