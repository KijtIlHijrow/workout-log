"""Stamp a new version into index.html, doses/index.html, questions/index.html and version.txt, then commit and push.
Open pages see the new version.txt and reload by themselves."""
import re, subprocess, sys, datetime, zoneinfo
v = datetime.datetime.now(zoneinfo.ZoneInfo("Europe/Malta")).strftime("%Y-%m-%d %H:%M:%S")
for page in ("index.html", "doses/index.html", "questions/index.html"):
    s = open(page, encoding="utf-8").read()
    s = re.sub(r'var VERSION="[^"]*";', 'var VERSION="%s";' % v, s, count=1)
    open(page, "w", encoding="utf-8", newline="\n").write(s)
open("version.txt", "w", encoding="utf-8", newline="\n").write(v + "\n")
msg = sys.argv[1] if len(sys.argv) > 1 else "Update"
open(".commitmsg", "w", encoding="utf-8").write(msg + "\n\nCo-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>\n")
subprocess.run(["git", "add", "-A"], check=True)
subprocess.run(["git", "commit", "-F", ".commitmsg"], check=True)
subprocess.run(["git", "push"], check=True)
print("Version", v)
