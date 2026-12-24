"""Write the SideStore source for the Workouts app (release asset source.json).
SideStore reads it, sees a newer version and offers the update with a notification.
Usage: python3 make-source.py <Workouts.ipa> <WorkoutLog.app> <out.json>"""
import datetime, hashlib, json, os, plistlib, sys

ipa, app, out = sys.argv[1:4]
info = plistlib.load(open(os.path.join(app, "Info.plist"), "rb"))
data = open(ipa, "rb").read()
site = "https://kijtilhijrow.github.io/workout-log/"
icon = "https://raw.githubusercontent.com/KijtIlHijrow/workout-log/main/ios/App/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
source = {
    # No "version" key: a v1 source, so SideStore skips the entitlement list check.
    # Identifier and bundle id stay the Workouts ones, so the installed app updates in place.
    "name": "My Apps",
    "identifier": "app.workoutlog.source",
    "website": site,
    "iconURL": icon,
    "tintColor": "0f9bb5",
    "apps": [{
        "name": "My Apps",
        "bundleIdentifier": info["CFBundleIdentifier"],
        "developerName": "Keith",
        "localizedDescription": "Workouts (with the rest alarm), Doses, Questions, Drafts and Sell My Stuff in one app.",
        "iconURL": icon,
        "tintColor": "0f9bb5",
        "versions": [{
            "version": info["CFBundleShortVersionString"],
            "buildVersion": info["CFBundleVersion"],
            "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "localizedDescription": "Built from " + os.environ.get("GITHUB_SHA", "local")[:7],
            "downloadURL": "https://github.com/KijtIlHijrow/workout-log/releases/download/app/Workouts.ipa",
            "size": len(data),
            "sha256": hashlib.sha256(data).hexdigest(),
            "minOSVersion": "26.0",
        }],
    }],
    "news": [],
}
json.dump(source, open(out, "w"), indent=2)
print(info["CFBundleIdentifier"], info["CFBundleShortVersionString"], info["CFBundleVersion"], len(data))
