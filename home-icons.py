"""Home Screen icons that open one part of My Apps: py -3 home-icons.py workouts doses ...
Writes home-icons.mobileconfig, an iPhone profile with one Web Clip per app id you name. Each opens myapps://<id>,
so the installed My Apps must know that link. Installing a newer profile replaces the older one (same identifier)."""
import io, pathlib, plistlib, sys, uuid
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parent
NAMES = {"workouts": "Workouts", "doses": "Doses", "questions": "Questions", "drafts": "Drafts",
         "sell": "Sell My Stuff", "shortcuts": "Shortcuts"}  # the ids in ios/App/MyApps.swift


def uid(name):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "myapps-home-icons/" + name)).upper()


def icon(app):
    out = io.BytesIO()
    tile = ROOT / f"ios/App/Assets.xcassets/tile-{app}.imageset/icon-512.png"
    Image.open(tile).convert("RGB").resize((180, 180), Image.LANCZOS).save(out, "PNG")
    return out.getvalue()


def payload(kind, name, title, **more):
    return {"PayloadType": kind, "PayloadVersion": 1, "PayloadIdentifier": "app.workoutlog.icons" + name,
            "PayloadUUID": uid(name), "PayloadDisplayName": title, **more}


def main():
    apps = sys.argv[1:]
    if not apps or set(apps) - set(NAMES):
        sys.exit("Name one or more of: " + ", ".join(NAMES))
    # FullScreen has to stay on: without it iOS sends myapps:// to the default browser, which shows an error page
    # (iPhone test, 30 Dec 2026). Its price is an empty black card in the app switcher.
    clips = [payload("com.apple.webClip.managed", "." + a, NAMES[a], Label=NAMES[a], URL=f"myapps://{a}",
                     Icon=icon(a), FullScreen=True, IsRemovable=True, Precomposed=True) for a in apps]
    profile = payload("Configuration", "", "My Apps icons", PayloadContent=clips, PayloadRemovalDisallowed=False,
                      PayloadDescription="Adds Home Screen icons that open My Apps: " + ", ".join(NAMES[a] for a in apps))
    (ROOT / "home-icons.mobileconfig").write_bytes(plistlib.dumps(profile))


main()
