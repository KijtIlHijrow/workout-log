"""Publish the files you name, and only those: py -3 deploy.py "message" index.html test-ui.py
It stamps a new version into every page and version.txt, then commits and pushes.
Open pages see the new version.txt and reload by themselves.

Several chats can work in this folder at once (27 Dec 2026: one chat's deploy published another's edits).
A page you did not name gets only its new version line published: other edits in it stay on disk.
Two chats' edits inside one file can't be told apart, so naming that file publishes both."""
import datetime, os, pathlib, re, subprocess, sys, tempfile, zoneinfo

PAGES = ("index.html", "doses/index.html", "questions/index.html", "budget/index.html")
ROOT = pathlib.Path(__file__).resolve().parent


def git(*args, data=None, index=None):
    env = {**os.environ, "GIT_INDEX_FILE": index} if index else None
    r = subprocess.run(["git", *args], cwd=ROOT, input=data, env=env, stdout=subprocess.PIPE)
    if r.returncode:
        sys.exit(f"git {args[0]} failed, see the message above.")
    return r.stdout


def changed():
    """Every file that differs from the last commit, new and deleted ones too."""
    out = git("diff", "--name-only", "--no-renames", "-z", "HEAD") + git("ls-files", "--others", "--exclude-standard", "-z")
    return {f for f in out.decode().split("\0") if f}


def stamp(data, version):
    return re.sub(rb'var VERSION="[^"]*";', b'var VERSION="%s";' % version.encode(), data, count=1)


def main():
    dirty = changed()
    listing = "\n  ".join(sorted(dirty)) or "(none)"
    if len(sys.argv) < 3:
        sys.exit(f'Name the files you changed: py -3 deploy.py "message" <file> ...\nChanged now:\n  {listing}')
    names = {pathlib.PurePath(os.path.normpath(f)).as_posix() for f in sys.argv[2:]}
    if names - dirty:
        sys.exit(f"Not a changed file: {', '.join(sorted(names - dirty))}. Nothing is published. Changed now:\n  {listing}")

    version = datetime.datetime.now(zoneinfo.ZoneInfo("Europe/Malta")).strftime("%Y-%m-%d %H:%M:%S")
    head = git("rev-parse", "HEAD").decode().strip()
    # On disk every page gets the new version line, so it matches what is published.
    for page in PAGES:
        if (ROOT / page).is_file():
            (ROOT / page).write_bytes(stamp((ROOT / page).read_bytes(), version))
    (ROOT / "version.txt").write_bytes(version.encode() + b"\n")

    # The commit is built in an index of its own, so nothing another chat edited or staged gets in.
    with tempfile.TemporaryDirectory() as tmp:
        index = os.path.join(tmp, "index")
        git("read-tree", head, index=index)
        git("add", "-A", "--", *(":(literal)" + n for n in sorted(names)), index=index)
        for page in PAGES:
            if page not in names:
                blob = git("hash-object", "-w", "--stdin", data=stamp(git("show", f"{head}:{page}"), version)).decode().strip()
                git("update-index", "--cacheinfo", f"100644,{blob},{page}", index=index)
        git("add", "--", "version.txt", index=index)
        tree = git("write-tree", index=index).decode().strip()
    message = sys.argv[1] + "\n\nCo-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>\n"
    commit = git("commit-tree", tree, "-p", head, data=message.encode()).decode().strip()
    # Git refuses this if another chat committed since `head` was read, so its commit is never undone. Then run it again.
    git("update-ref", "-m", "deploy.py", "HEAD", commit, head)
    git("reset", "-q", "--", *(":(literal)" + n for n in sorted(names | {*PAGES, "version.txt"})))
    git("push")

    print("Published:", ", ".join(sorted(names)))
    left = changed()
    if left:
        print("Not published, changed by you or another chat:", ", ".join(sorted(left)))
    print("Version", version)


main()
