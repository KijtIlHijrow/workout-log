"""Run the Workout Log in headless Chrome with a fake sign-in and the real log, then check set logging.

Usage (PC, from this folder):
    py -3 read-log.py > %TEMP%/wl.json
    py -3 test-ui.py %TEMP%/wl.json <screenshot folder>
    py -3 test-hop.py %TEMP%/wl.json <screenshot folder>   (move to the next box; can run at the same time)

Notes: run without -I (Playwright lives in the user site-packages). It uses installed Chrome
(channel="chrome"), as Playwright's own browser is not downloaded. Nothing is saved online:
the Supabase calls are stubbed. Add checks for each new change at the end.
"""
import datetime, json, pathlib, sys
from playwright.sync_api import sync_playwright

app = pathlib.Path(__file__).resolve().parent
# Today's workout is left out, so every card starts empty (27 Dec 2026: hip thrusts logged that day failed the "Optional" check).
today = datetime.date.today().isoformat()
rows = [{"id": r["id"], "data": r["data"]} for r in json.load(open(sys.argv[1], encoding="utf-8")) if not r["id"].startswith(today)]
# A set with no reps (a workout left halfway) can't be repeated by "Same as last time", so leave such exercises out.
for r in rows:
    r["data"]["sets"] = {k: v for k, v in r["data"]["sets"].items() if all(s["w"] is not None and s["r"] is not None for s in v)}
out = pathlib.Path(sys.argv[2] if len(sys.argv) > 2 else ".")
stub = """window.supabase={createClient:function(){var q={select:function(){return q},limit:function(){return Promise.resolve({data:ROWS})},upsert:function(){return Promise.resolve({})}};
return {auth:{getSession:function(){return Promise.resolve({data:{session:{}}})}},from:function(){return q}}}};""".replace("ROWS", json.dumps(rows))


def serve(route):
    f = app / (route.request.url.split("http://t/")[1].split("?")[0] or "index.html")
    route.fulfill(path=str(f)) if f.is_file() else route.fulfill(status=404)


with sync_playwright() as p:
    b = p.chromium.launch(channel="chrome")
    pg = b.new_page(viewport={"width": 375, "height": 900})
    pg.route("**/supabase.min.js", lambda r: r.fulfill(body=stub, content_type="text/javascript"))
    pg.route("http://t/**", serve)
    errs = []
    pg.on("pageerror", lambda e: errs.append(str(e)))
    pg.goto("http://t/index.html")
    pg.wait_for_timeout(800)
    v = pg.input_value
    tag = lambda sel: pg.locator(sel).locator("xpath=ancestor::section").locator(".tag").inner_text()

    # Set logging (12 Dec 2026). Day 1 has an earlier workout, so "Last time" numbers exist.
    pg.click("#day-d1")
    pg.wait_for_timeout(200)
    ex = "incline-dumbbell-press"
    pg.fill(f"#w-{ex}-0", "46"); print("set 2 copies set 1 kg:", v(f"#w-{ex}-1") == "46")
    pg.fill(f"#w-{ex}-1", "45"); pg.fill(f"#w-{ex}-0", "48"); print("typed set 2 kg stays:", v(f"#w-{ex}-1") == "45")
    pg.fill(f"#r-{ex}-0", "30"); print("New best tag:", tag(f"#w-{ex}-0") == "New best")
    # "Same as last time" fills one set per tap (fixed 12 Dec 2026: it used to fill both and mark Done after set 1).
    ex2 = "dumbbell-bench"; btn = f".same[data-same='{ex2}']"
    print("button label:", pg.inner_text(btn))
    pg.click(btn); pg.wait_for_timeout(200)
    print("tap 1 fills set 1 only:", v(f"#w-{ex2}-0") != "" and v(f"#r-{ex2}-0") != "" and v(f"#r-{ex2}-1") == "",
          "| tag:", tag(f"#w-{ex2}-0"), "| label now:", pg.inner_text(btn))
    pg.click(btn); pg.wait_for_timeout(200)
    print("tap 2 fills set 2:", v(f"#r-{ex2}-1") != "", "| tag:", tag(f"#w-{ex2}-0"), "| button hidden:", pg.locator(btn).is_hidden())

    # Keyboard tick (Enter) on an empty box saves the placeholder number (14 Dec 2026).
    ids = pg.eval_on_selector_all("#list .row input", "es=>es.filter(e=>!e.value&&e.placeholder).slice(0,2).map(e=>e.id)")
    for i in ids:
        sel = "#" + i; ph = pg.get_attribute(sel, "placeholder")
        pg.focus(sel); pg.keyboard.press("Enter")
        print("tick saves placeholder:", v(sel) == ph, "|", i, "=", ph)
    print("found empty boxes with placeholders:", len(ids))
    sel = f"#r-{ex}-0"; pg.focus(sel); pg.keyboard.press("Enter"); print("tick keeps typed value:", v(sel) == "30")
    # The first save sets "started", and later saves keep it (28 Dec 2026).
    doc = lambda: pg.evaluate(f"JSON.parse(localStorage.getItem('workout-log-cache'))['{today}-d1']")
    pg.wait_for_timeout(900); one = doc(); pg.fill(sel, "31"); pg.wait_for_timeout(900); two = doc(); pg.fill(sel, "30")
    print("start time saved once:", one["started"] > 0 and two["started"] == one["started"] and two["updated"] > one["updated"])
    # iPhone's tick ("Done") sends no Enter: it only blurs, with no tap in the page (fixed 14 Dec 2026).
    ids = pg.eval_on_selector_all("#list .row input", "es=>es.filter(e=>!e.value&&e.placeholder).slice(0,3).map(e=>e.id)")
    a, b2, c = ("#" + i for i in ids)
    pg.wait_for_timeout(700)  # the page ignores a blur within 600 ms of a tap
    pg.focus(a); pg.evaluate("document.activeElement.blur()"); pg.wait_for_timeout(100)
    print("iPhone tick saves placeholder:", v(a) == pg.get_attribute(a, "placeholder"))
    pg.focus(b2); pg.mouse.click(5, 5); pg.wait_for_timeout(100); print("tap elsewhere leaves box empty:", v(b2) == "")
    pg.focus(b2); pg.focus(c); pg.wait_for_timeout(100); print("move to another box leaves box empty:", v(b2) == "")

    # Optional Hip Thrust Machine card on Day 3, before the calf raise (14 Dec 2026).
    pg.click("#day-d3"); pg.wait_for_timeout(200)
    names = pg.eval_on_selector_all("#list section h2, #list section h3", "es=>es.map(e=>e.textContent.trim())")
    print("Day 3 optional order:", [n for n in names if "Hip Thrust" in n or "Calf" in n or "Hip Abd" in n])
    print("hip thrust optional, no switch:", tag("#w-hip-thrust-machine-0") == "Optional",
          "| switch buttons:", pg.locator("#list .swap").count() - 0)
    pg.fill("#w-hip-thrust-machine-0", "40"); pg.fill("#r-hip-thrust-machine-0", "8"); pg.wait_for_timeout(100)
    print("hip thrust counts once started:", tag("#w-hip-thrust-machine-0") != "Optional")
    pg.click("#day-d3"); pg.evaluate("document.getElementById('scroll').scrollTo(0,0)")

    # Rest bar runs the shortcut with no x-success: the log is a Home Screen app, and a return link opens Chrome (19 Dec 2026).
    print("rest bar plain shortcut:", pg.get_attribute("#rest", "href") == "shortcuts://run-shortcut?name=Rest%20Timer")

    # In the Workouts iPhone app, the bar posts 120 to the app instead of opening Shortcuts (19 Dec 2026).
    pg2 = b.new_page(viewport={"width": 375, "height": 900})
    pg2.add_init_script("window.sent=[];window.webkit={messageHandlers:{rest:{postMessage:function(s){window.sent.push(s);setTimeout(function(){wlRestResult('Rest timer started')},10)}}}}")
    pg2.route("**/supabase.min.js", lambda r: r.fulfill(body=stub, content_type="text/javascript"))
    pg2.route("http://t/**", serve)
    pg2.on("pageerror", lambda e: errs.append(str(e)))
    pg2.goto("http://t/index.html"); pg2.wait_for_timeout(800)
    pg2.click("#rest"); pg2.wait_for_timeout(100)
    print("app bar posts 120 to the app:", pg2.evaluate("window.sent") == [120], "| no href:", pg2.get_attribute("#rest", "href") is None,
          "| shows result:", pg2.inner_text("#rest") == "Rest timer started", "| url unchanged:", pg2.url == "http://t/index.html")
    pg2.close()

    out.mkdir(parents=True, exist_ok=True)
    pg.screenshot(path=str(out / "workout-log-375.png"))

    # App layout (22 Dec 2026), with the iPhone's status bar and home bar. My Apps draws a round Home button over the page
    # at x 10-46, y 2-38 below the status bar. Before this, the bar covered the day title at the top of the page.
    for name, w, h, top, bottom in (("iphone-14-pro-max", 430, 932, 59, 34), ("small-iphone", 375, 667, 20, 0)):
        for scheme in ("dark", "light"):
            pg3 = b.new_page(viewport={"width": w, "height": h}, device_scale_factor=2, color_scheme=scheme)
            pg3.context.new_cdp_session(pg3).send("Emulation.setSafeAreaInsetsOverride", {"insets": {"top": top, "bottom": bottom}})
            pg3.route("**/supabase.min.js", lambda r: r.fulfill(body=stub, content_type="text/javascript"))
            pg3.route("http://t/**", serve)
            pg3.on("pageerror", lambda e: errs.append(str(e)))
            pg3.goto("http://t/index.html"); pg3.wait_for_timeout(500)
            pg3.click("#day-d1"); pg3.wait_for_timeout(100)
            # My Apps' Home button, drawn where the app draws it.
            pg3.evaluate("t=>{var e=document.createElement('div');e.id='fakeHome';e.style.cssText='position:fixed;z-index:9;left:10px;width:36px;height:36px;border-radius:50%;background:#8886;top:'+(t+2)+'px';document.body.appendChild(e)}", top)
            box = lambda sel: pg3.locator(sel).first.bounding_box()
            home, bar, head, status = box("#fakeHome"), box(".bar"), box(".head"), box("#status")
            text = pg3.evaluate("()=>{var r=document.createRange();r.selectNodeContents(document.getElementById('dayTitle'));var b=r.getBoundingClientRect();return [b.left,b.right,b.top]}")
            print(name, scheme, "| title clear of Home:", text[0] >= home["x"] + home["width"], "| title clear of status:", text[1] <= status["x"],
                  "| title below status bar:", text[2] >= top, "| nothing under the bar:", head["y"] >= bar["y"] + bar["height"],
                  "| bar height:", round(bar["height"] - top), "| no sideways scroll:", pg3.evaluate("document.documentElement.scrollWidth<=innerWidth"),
                  "| day labels fit:", pg3.evaluate("[...document.querySelectorAll('.days span')].every(e=>e.scrollWidth<=e.parentNode.clientWidth)"))
            pg3.screenshot(path=str(out / f"{name}-{scheme}.png"))
            if scheme == "dark":
                pg3.locator(".foot button", has_text="Progress").first.click()
                pg3.evaluate("document.getElementById('scroll').scrollTo(0,250)"); pg3.wait_for_timeout(100)
                pg3.screenshot(path=str(out / f"{name}-scrolled.png"))
                pg3.evaluate("document.getElementById('scroll').scrollTo(0,99999)"); pg3.wait_for_timeout(100)
                print("  last line clear of the rest bar:", box(".ver")["y"] + box(".ver")["height"] <= box(".rest")["y"])
            # Keyboard open (22 Dec 2026): iOS slides the visible area 56 px down the page. Chrome can't do that, so fake the numbers.
            pg3.evaluate("document.getElementById('scroll').scrollTo(0,250)"); pg3.wait_for_timeout(100)
            slide = "y=>{Object.defineProperty(visualViewport,'offsetTop',{value:y,configurable:true});visualViewport.dispatchEvent(new Event('scroll'))}"
            pg3.evaluate(slide, 56); up = box(".bar")["y"]
            pg3.evaluate(slide, 0); down = box(".bar")["y"]
            print("  bar follows the keyboard slide:", up == 56, "| back after it:", down == 0)
            pg3.close()
    # iPhone tap on a box (22 Dec 2026): the page scrolls the box above the keyboard itself, then focuses it with no iOS slide.
    for w, h, top in ((430, 932, 59), (375, 667, 20)):
        cx = b.new_context(viewport={"width": w, "height": h}, has_touch=True, is_mobile=True, user_agent="Mozilla/5.0 (iPhone)")
        pg4 = cx.new_page()
        cdp = cx.new_cdp_session(pg4)
        cdp.send("Emulation.setSafeAreaInsetsOverride", {"insets": {"top": top, "bottom": 34}})
        pg4.add_init_script("window.how=[];var f0=HTMLElement.prototype.focus;HTMLElement.prototype.focus=function(o){window.how.push(!!(o&&o.preventScroll));return f0.call(this,o)}")
        pg4.route("**/supabase.min.js", lambda r: r.fulfill(body=stub, content_type="text/javascript"))
        pg4.route("http://t/**", serve)
        pg4.on("pageerror", lambda e: errs.append(str(e)))
        pg4.goto("http://t/index.html"); pg4.wait_for_timeout(500)
        pg4.touchscreen.tap(*(lambda r: (r["x"] + 20, r["y"] + 20))(pg4.locator("#day-d1").bounding_box())); pg4.wait_for_timeout(100)
        n = pg4.locator("#list .row input").count()
        # The first tap after a load is left to iOS: a script opened no keyboard then.
        r = pg4.locator("#list .row input").first.bounding_box(); pg4.touchscreen.tap(r["x"] + 20, r["y"] + 20); pg4.wait_for_timeout(100)
        print(w, "first tap left to iOS:", pg4.evaluate("window.how.length===0&&document.activeElement===document.querySelector('#list .row input')"))
        pg4.evaluate("H=>{Object.defineProperty(visualViewport,'height',{value:H,configurable:true});visualViewport.dispatchEvent(new Event('resize'))}", h * .54)
        pg4.evaluate("document.activeElement.blur()"); pg4.wait_for_timeout(100)
        for i in (0, 5, n - 1):
            id_ = pg4.evaluate("i=>{var e=document.querySelectorAll('#list .row input')[i];document.getElementById('scroll').scrollBy(0,e.getBoundingClientRect().bottom-innerHeight+90);return e.id}", i)
            pg4.wait_for_timeout(100)
            r = pg4.locator("#" + id_).bounding_box(); pg4.evaluate("window.how=[]")
            pg4.touchscreen.tap(r["x"] + 20, r["y"] + 20); pg4.wait_for_timeout(100)
            r = pg4.locator("#" + id_).bounding_box(); bar = pg4.locator(".bar").first.bounding_box()
            pg4.keyboard.type("7")
            print(w, "tap box", i, "| focused, no slide:", pg4.evaluate("document.activeElement.id") == id_ and pg4.evaluate("window.how") == [True],
                  "| above keyboard:", r["y"] + r["height"] <= h * .54, "| below bar:", r["y"] >= bar["y"] + bar["height"], "| types:", pg4.input_value("#" + id_).endswith("7"))
        pg4.evaluate("document.activeElement.blur()"); pg4.wait_for_timeout(100)
        print("  spare space gone after close:", pg4.evaluate("document.getElementById('scroll').style.getPropertyValue('--kb')") == "",
              "| page itself never scrolls:", pg4.evaluate("(window.scrollTo(0,500),window.scrollY===0&&document.documentElement.scrollHeight<=innerHeight)"))
        # A load that ends just after a tap (app opened or back in view) must not redraw the list under the open box.
        pg5 = cx.new_page()
        pg5.route("**/supabase.min.js", lambda r: r.fulfill(body=stub, content_type="text/javascript")); pg5.route("http://t/**", serve)
        pg5.on("pageerror", lambda e: errs.append(str(e)))
        pg5.goto("http://t/index.html"); pg5.wait_for_timeout(500)
        pg5.evaluate("window.box0=document.querySelector('#list .row input');box0.focus();document.dispatchEvent(new Event('visibilitychange'))"); pg5.wait_for_timeout(200)
        kept = pg5.evaluate("document.activeElement===box0&&box0.isConnected")
        pg5.mouse.click(5, 5); pg5.evaluate("document.activeElement.blur()"); pg5.wait_for_timeout(100)
        print("  load keeps the open box:", kept, "| list redrawn after it closes:", pg5.evaluate("!box0.isConnected"), "| nothing filled in:", pg5.evaluate("[...document.querySelectorAll('#list .row input')].filter(e=>e.value).length") == pg5.evaluate("(document.dispatchEvent(new Event('visibilitychange')),[...document.querySelectorAll('#list .row input')].filter(e=>e.value).length)"))
        pg5.close()
        # A drag that starts on a box scrolls the page and opens no keyboard.
        pg4.evaluate("document.getElementById('scroll').scrollTo(0,300)"); pg4.wait_for_timeout(100)
        x, y = pg4.evaluate("()=>{var e=[...document.querySelectorAll('#list .row input')].map(e=>e.getBoundingClientRect()).find(r=>r.top>innerHeight*.4);return [e.left+20,e.top+20]}")
        cdp.send("Input.dispatchTouchEvent", {"type": "touchStart", "touchPoints": [{"x": x, "y": y}]})
        for d in (20, 60, 100): cdp.send("Input.dispatchTouchEvent", {"type": "touchMove", "touchPoints": [{"x": x, "y": y - d}]})
        cdp.send("Input.dispatchTouchEvent", {"type": "touchEnd", "touchPoints": []}); pg4.wait_for_timeout(100)
        print("  drag opens no keyboard:", pg4.evaluate("document.activeElement.tagName") != "INPUT")
        # iPhone tick after a tap still saves last time's number; moving from box to box still leaves an empty box empty.
        ids = pg4.eval_on_selector_all("#list .row input", "es=>es.filter(e=>!e.value&&e.placeholder).slice(0,2).map(e=>e.id)")
        def tap(i):
            pg4.locator("#" + i).evaluate("e=>e.scrollIntoView({block:'center'})"); pg4.wait_for_timeout(100)
            r = pg4.locator("#" + i).bounding_box(); pg4.touchscreen.tap(r["x"] + 20, r["y"] + 20); pg4.wait_for_timeout(100)
        tap(ids[0]); tap(ids[1])
        print("  move to another box leaves box empty:", pg4.input_value("#" + ids[0]) == "")
        pg4.wait_for_timeout(700); pg4.evaluate("document.activeElement.blur()"); pg4.wait_for_timeout(100)
        print("  tick after a tap saves placeholder:", pg4.input_value("#" + ids[1]) == pg4.get_attribute("#" + ids[1], "placeholder"))
        cx.close()
    # Day labels go from red (done last) to green (longest ago, so next due) (27 Dec 2026). Fake logs, nothing from the real one.
    def steps(ago):
        day = lambda n: (datetime.date.today() - datetime.timedelta(days=n)).isoformat()
        fake = [{"id": f"{day(n)}-{k}", "data": {"date": day(n), "day": k, "sets": {"squat": [{"w": 50, "r": 8}]}}} for k, n in ago.items()]
        pg6 = b.new_page(viewport={"width": 375, "height": 900})
        pg6.route("**/supabase.min.js", lambda r: r.fulfill(body=stub.replace(json.dumps(rows), json.dumps(fake)), content_type="text/javascript"))
        pg6.route("http://t/**", serve); pg6.on("pageerror", lambda e: errs.append(str(e)))
        pg6.goto("http://t/index.html"); pg6.wait_for_timeout(500)
        got = pg6.eval_on_selector_all("#days .ago", "es=>es.map(e=>+e.className.match(/due(\\d)/)[1])")
        pg6.close()
        return got
    print("day colours, oldest is green:", steps({"d1": 9, "d2": 1, "d3": 30, "d4": 3, "d5": 5}) == [3, 0, 4, 1, 2])
    print("day colours, same date shares one, never done is green:", steps({"d1": 2, "d2": 2, "d3": 0, "d4": 6}) == [1, 1, 0, 3, 4])
    print("day colours, empty log all green:", steps({}) == [4] * 5)
    print("day buttons show muscles, no number:", pg.eval_on_selector_all("#days button", "es=>es.map(e=>[...e.children].slice(0,-1).map(c=>c.textContent).join(' '))") == ["Chest triceps", "Back biceps", "Legs", "Chest back", "Arms delts"])
    bar = pg.evaluate("[document.querySelector('.bar').offsetHeight,...[...document.querySelectorAll('#days button')].map(e=>e.scrollWidth-e.clientWidth)]")
    print("bar still 127 px high, labels fit:", bar[0] <= 127 and max(bar[1:]) <= 0, bar)
    for scheme in ("light", "dark"):
        pg.emulate_media(color_scheme=scheme); pg.locator(".bar").screenshot(path=str(out / f"days-{scheme}.png"))
    print("page errors:", errs or "none")
    b.close()
