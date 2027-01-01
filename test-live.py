"""Test the live location server and page with a made-up position. Usage: py -3 test-live.py <screenshot folder>
Uses the real server (its own test shares, stopped at the end) and the local live/index.html.
Needs the key in %LOCALAPPDATA%/claude-secrets/live-share-key.dpapi (made by iPhone Shortcuts/supabase/deploy_live_share.py)."""
import json, math, os, subprocess, sys, threading, time, urllib.error, urllib.request
from pathlib import Path
from playwright.sync_api import sync_playwright

API = "https://cnetfzepibbdrmnwdqmy.supabase.co/functions/v1/live-share"
PAGE = "https://kijtilhijrow.github.io/workout-log/live/"
HTML = (Path(__file__).parent / "live" / "index.html").read_text(encoding="utf-8")
OUT = Path(sys.argv[1])
SECRET = Path(os.environ["LOCALAPPDATA"]) / "claude-secrets" / "live-share-key.dpapi"
KEY = subprocess.run(["powershell", "-NoProfile", "-Command",
    f"$e = Get-Content '{SECRET}' | ConvertTo-SecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto("
    "[Runtime.InteropServices.Marshal]::SecureStringToBSTR($e))"], capture_output=True, text=True, check=True).stdout.strip()
failed = 0


def check(name, ok, got=""):
    global failed
    failed += not ok
    print("PASS" if ok else "FAIL", name, "" if ok else got)


def ask(body=None, query="", key=KEY):
    req = urllib.request.Request(API + query, data=None if body is None else json.dumps(body).encode(),
                                 headers={"x-key": key, "Content-Type": "application/json", "User-Agent": "test-live"})
    try:
        with urllib.request.urlopen(req, timeout=40) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def move(share, lat, lng, age=0, **more):
    return ask(more | {"action": "update", "id": share, "lat": lat, "lng": lng, "acc": 8, "age_s": age})


check("start with a wrong key is refused", ask({"action": "start", "minutes": 40}, key="wrong")[0] == 403)
status, started = ask({"action": "start", "minutes": 40})
check("start gives a link id", status == 200 and len(started["id"]) == 22, started)
a = started["id"]
status, short = ask({"action": "start", "minutes": 1})
b, b_from = short["id"], time.time()
check("a made-up id shows nothing", ask(query="?id=" + "A" * 22)[0] == 404)
check("a wrong position is refused", move(a, 200, 0)[0] == 400)
c = ask({"action": "start", "minutes": "2"})[1]["id"]
threading.Timer(4, lambda: move(c, 35.8989, 14.5146)).start()
status, sent = ask({"action": "ready", "id": c, "minutes": "40"})
check("ready waits for the first position, then gives the message", sent.get("text") == f"My live location for 40 min: {PAGE}#{c}", sent)
ask({"action": "stop", "id": c})
c = ask({"action": "start", "minutes": 2})[1]["id"]
sent = ask({"action": "ready", "id": c, "minutes": "40"})[1]
check("with no position there is no message, and the share ends", "text" not in sent and ask(query="?id=" + c)[0] == 404, sent)
check("ready needs the key", ask({"action": "ready", "id": c}, key="wrong")[0] == 403)

with sync_playwright() as p:
    browser = p.chromium.launch(channel="chrome")
    ctx = browser.new_context(viewport={"width": 375, "height": 720}, device_scale_factor=2, is_mobile=True, has_touch=True)
    ctx.route(PAGE + "**", lambda r: r.fulfill(body=HTML, content_type="text/html"))
    page = ctx.new_page()
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    text = lambda: page.inner_text("main")
    page.goto(PAGE + "#" + a)
    page.wait_for_function("document.getElementById('sub').textContent.includes('Waiting')", timeout=15000)
    check("before the first position it says so", "40 min left" in text(), text())
    check("no Google Maps button yet", not page.is_visible("#go"))
    check("a position is accepted", move(a, 35.8989, 14.5146)[0] == 200)
    page.wait_for_selector("#go", state="visible", timeout=15000)
    page.wait_for_timeout(2500)
    check("live text", "Keith is live, updated" in text(), text())
    page.wait_for_function("performance.getEntriesByType('resource').filter(r=>r.name.includes('.pbf')).length>3", timeout=20000)
    page.wait_for_timeout(3000)
    check("map tiles load", True)
    page.screenshot(path=OUT / "live-375.png")
    spot = "document.querySelector('.dot').getBoundingClientRect().x"
    x = page.evaluate(spot)
    move(a, 35.8989, 14.5160)
    page.wait_for_function(f"Math.abs({spot}-{x})>20", timeout=15000)
    check("the dot moves by itself", True)
    check("Google Maps gets the new position", "35.8989,14.516" in page.get_attribute("#go", "href"))
    check("with no arrival time the page shows only the minutes left", "min left" in text() and "arrival" not in text(), text())
    head = lambda start: page.wait_for_function(f"document.getElementById('head').textContent.startsWith('{start}')", timeout=15000)
    move(a, 35.8989, 14.5160, eta_s=1380)
    head("23 min")
    want = {time.strftime("%H:%M", time.localtime(time.time() + 1380 + d)) for d in (-15, 0)}
    check("the arrival time is right", any(w in text() for w in want) and "Drive left" in text() and "Link ends in" in text(), text())
    page.screenshot(path=OUT / "live-eta-375.png")
    move(a, 35.8989, 14.5160, eta_s=2400)
    page.wait_for_function("document.getElementById('head').textContent==='40 min'", timeout=15000)
    check("a later arrival time shows by itself", True)
    move(a, 35.8989, 14.5160, eta_s=20)
    head("Arriving now")
    check("under a minute it says Arriving now", "arrival" not in text(), text())
    move(a, 35.8989, 14.5160, eta_s=-5)
    page.wait_for_function("document.getElementById('head').textContent.endsWith('min left')", timeout=15000)
    check("a wrong or missing arrival time goes away", "arrival" not in text() and not page.evaluate("document.body.classList.contains('eta')"), text())
    move(a, 35.8989, 14.5160, age=300)
    page.wait_for_function("document.getElementById('sub').textContent.includes('No new position')", timeout=15000)
    check("an old position is shown as old", "5 min ago" in text(), text())
    page.screenshot(path=OUT / "live-old-375.png")
    check("nothing scrolls sideways", page.evaluate("document.documentElement.scrollWidth<=innerWidth"))
    turned = lambda: page.evaluate("+(document.querySelector('.maplibregl-ctrl-compass .maplibregl-ctrl-icon').style.transform.match(/rotate\\((-?[\\d.]+)deg/))[1]")
    check("north is on top at first", abs(turned()) < 0.1, turned())
    touch = ctx.new_cdp_session(page)
    def fingers(kind, deg):
        r = math.radians(deg)
        pts = [{"x": 187 + s * 80 * math.cos(r), "y": 260 + s * 80 * math.sin(r), "id": i} for i, s in enumerate((1, -1))]
        touch.send("Input.dispatchTouchEvent", {"type": kind, "touchPoints": [] if kind == "touchEnd" else pts})
        page.wait_for_timeout(20)
    fingers("touchStart", 0)
    for deg in range(3, 121, 3):
        fingers("touchMove", deg)
    fingers("touchEnd", 0)
    page.wait_for_timeout(3000)
    check("two fingers turn the map", 60 < abs(turned()) < 180, turned())
    page.screenshot(path=OUT / "live-turned-375.png")
    check("a turn does not stop the follow", not page.is_visible("#back"))
    was = turned()
    move(a, 35.9100, 14.5160)
    page.wait_for_timeout(8000)
    box, area = page.locator(".dot").bounding_box(), page.locator("#map").bounding_box()
    check("the map follows the dot out of view", 0 < box["x"] < area["width"] and 0 < box["y"] < area["height"], box)
    check("the map stays turned when it follows", abs(turned() - was) < 0.1, (was, turned()))
    page.tap(".maplibregl-ctrl-compass")
    page.wait_for_timeout(1500)
    check("the compass puts north back on top", abs(turned()) < 0.1, turned())
    spot_xy = lambda: page.evaluate("(()=>{const r=document.querySelector('.dot').getBoundingClientRect();return [r.x+13,r.y+13]})()")
    def drag(y):
        touch.send("Input.dispatchTouchEvent", {"type": "touchMove" if y else "touchEnd", "touchPoints": [{"x": 187, "y": y, "id": 0}] if y else []})
        page.wait_for_timeout(20)
    touch.send("Input.dispatchTouchEvent", {"type": "touchStart", "touchPoints": [{"x": 187, "y": 120, "id": 0}]})
    for y in range(130, 401, 15):
        drag(y)
    page.wait_for_timeout(200)
    drag(0)
    page.wait_for_selector("#back", state="visible", timeout=5000)
    page.wait_for_timeout(1500)
    there = spot_xy()
    for lat in (35.9100, 35.9000):  # first the same place, then a new one far outside the map
        move(a, lat, 14.5160)
        page.wait_for_timeout(6500)
        if lat == 35.9100:
            check("with the map moved away, a new position does not pull it back", math.dist(there, spot_xy()) < 2, (there, spot_xy()))
    off = spot_xy()
    check("also not when the dot leaves the map", not (0 < off[1] < page.locator("#map").bounding_box()["height"]) and page.is_visible("#back"), off)
    page.screenshot(path=OUT / "live-away-375.png")
    page.tap("#back")
    page.wait_for_timeout(1500)
    area, at = page.locator("#map").bounding_box(), spot_xy()
    check("the button puts the dot in the middle and goes away", math.dist(at, (area["width"] / 2, area["height"] / 2)) < 3 and not page.is_visible("#back"), (at, area))
    move(a, 35.9100, 14.5160)
    page.wait_for_timeout(7500)
    at = spot_xy()
    check("after the button the map follows again", 0 < at[0] < area["width"] and 0 < at[1] < area["height"], at)
    page.set_viewport_size({"width": 1280, "height": 900})
    page.wait_for_timeout(1500)
    page.screenshot(path=OUT / "live-1280.png")
    page.set_viewport_size({"width": 375, "height": 720})
    ask({"action": "stop", "id": a})
    page.wait_for_function("document.getElementById('head').textContent==='Sharing has ended'", timeout=15000)
    check("after Stop the map and button are gone", not page.is_visible("#map") and not page.is_visible("#go"))
    check("after Stop the position is gone from the server", ask(query="?id=" + a)[0] == 404)
    page.screenshot(path=OUT / "live-ended-375.png")
    check("no page errors", not errors, errors)
    browser.close()

move(b, 35.9, 14.5)
time.sleep(max(0, 62 - (time.time() - b_from)))
check("a 1-minute share ends by itself", ask(query="?id=" + b)[0] == 404)
check("an update after the end is refused", move(b, 35.9, 14.5)[0] == 410)
sys.exit(1 if failed else 0)
