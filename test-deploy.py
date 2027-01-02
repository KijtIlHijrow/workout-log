"""Check that deploy.py publishes only the files it is given: py -3 test-deploy.py
It runs in a temporary copy with its own fake GitHub, so nothing goes online."""
import pathlib, re, shutil, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
PAGES = ("index.html", "doses/index.html", "questions/index.html", "budget/index.html")

with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
    tmp = pathlib.Path(tmp)
    remote, w = tmp / "remote.git", tmp / "work"

    def git(*a, cwd=w):
        return subprocess.run(["git", *a], cwd=cwd, check=True, capture_output=True).stdout.decode()

    def deploy(*a):
        r = subprocess.run([sys.executable, "deploy.py", *a], cwd=w, capture_output=True, text=True)
        return r.returncode, r.stdout + r.stderr

    def edit(f, text):
        with open(w / f, "ab") as h:
            h.write(text.encode() + b"\n")

    live = lambda f: git("show", f"main:{f}", cwd=remote)
    files = lambda: set(git("show", "--name-only", "--format=", "main", cwd=remote).split())
    count = lambda: int(git("rev-list", "--count", "main", cwd=remote))

    git("init", "-q", "--bare", "-b", "main", str(remote), cwd=tmp)
    git("init", "-q", "-b", "main", str(w), cwd=tmp)
    git("config", "user.name", "Test"); git("config", "user.email", "test@example.com")
    for f in (*PAGES, "version.txt", "README.md", "test-ui.py", ".gitignore"):
        (w / f).parent.mkdir(exist_ok=True); shutil.copy(HERE / f, w / f)
    shutil.copy(HERE / "deploy.py", w / "deploy.py")
    git("add", "-A"); git("commit", "-qm", "start"); git("remote", "add", "origin", str(remote)); git("push", "-qu", "origin", "main")

    # Another chat: a half-done page, a staged file and a new file.
    edit("doses/index.html", "OTHER CHAT"); edit("README.md", "OTHER CHAT"); git("add", "README.md"); (w / "other.txt").write_text("x")

    edit("index.html", "MINE")
    n = count(); code, out = deploy("msg")
    print("no files named: stops and lists the changes:", code != 0 and count() == n and "doses/index.html" in out and "other.txt" in out)
    code, out = deploy("msg", ".")
    print("a folder is refused:", code != 0 and count() == n)
    code, out = deploy("msg", "index.html", "test-ui.py")
    print("an unchanged name is refused:", code != 0 and count() == n and "test-ui.py" in out)

    code, out = deploy("Mine", ".\\index.html" if sys.platform == "win32" else "./index.html")
    print("my page is live:", code == 0 and "MINE" in live("index.html"), "" if code == 0 else out)
    print("only my page and the version lines went:", files() == {*PAGES, "version.txt"})
    print("the other chat's edit is not live, but still on disk:", "OTHER CHAT" not in live("doses/index.html") and "OTHER CHAT" in (w / "doses/index.html").read_text("utf-8"))
    v = live("version.txt").strip()
    print("all pages carry the new version, live and on disk:", all(f'var VERSION="{v}";' in t for p in PAGES for t in (live(p), (w / p).read_text("utf-8"))))
    print("the other chat's changes are still there:", "README.md" in git("diff", "--cached", "--name-only") and set(git("status", "--porcelain").split()[1::2]) == {"doses/index.html", "README.md", "other.txt"})
    print("the reply names what stayed:", "doses/index.html" in out and "other.txt" in out)

    code, out = deploy("Theirs", "doses/index.html", "README.md", "other.txt")
    print("the other chat can then publish its own:", code == 0 and "OTHER CHAT" in live("doses/index.html") and "other.txt" in files() and "MINE" in live("index.html") and git("status", "--porcelain") == "")
    (w / "other.txt").unlink(); code, out = deploy("Delete", "other.txt")
    print("a deleted file goes too:", code == 0 and "other.txt" not in git("ls-tree", "-r", "--name-only", "main", cwd=remote).split())

    # Another chat commits while this deploy runs: the commit must stop, not undo theirs.
    s = (w / "deploy.py").read_text("utf-8")
    race = s.replace('    git("update-ref"', '    subprocess.run(["git", "commit", "-q", "--allow-empty", "-m", "race"], cwd=ROOT)\n    git("update-ref"', 1)
    (tmp / "race.py").write_text(race.replace("pathlib.Path(__file__).resolve().parent", f"pathlib.Path({str(w)!r})"), "utf-8")
    edit("index.html", "MINE 2"); n = count()
    r = subprocess.run([sys.executable, str(tmp / "race.py"), "Race", "index.html"], cwd=w, capture_output=True, text=True)
    print("two at once: stops, keeps the other commit:", race != s and r.returncode != 0 and count() == n and git("log", "-1", "--format=%s").strip() == "race")
    code, out = deploy("Again", "index.html")
    print("then it works on a second run:", code == 0 and "MINE 2" in live("index.html"), "" if code == 0 else out)
