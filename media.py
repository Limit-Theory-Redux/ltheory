#!/usr/bin/env python3
"""Adds pictures to the `pr_media` branch, with the date and the game's commit they show, and prints their links.

  python3 media.py add <category>/<work> <PR number> <game commit> name.jpg=path/to/file.jpg ...
  python3 media.py drop <category>/<work>        takes a folder off the branch; its old links go on working
  python3 media.py index        writes the overview pages again

Only pictures of finished code come here, as the game shows it: the number is its pull request's.
Drawings, mock-ups and samples of a plan don't: they stay with the plan.

Run it inside a clone of the repository. It touches no working folder and no other branch. A picture of the same
name is replaced: links go by commit, so pull requests that show the old one still do. `media.tsv` holds what is
known of each picture; the README files are made from it.
"""
import datetime, os, subprocess, sys, tempfile

BRANCH, RAW, WEB = "pr_media", "https://raw.githubusercontent.com/Limit-Theory-Redux/ltheory", "https://github.com/Limit-Theory-Redux/ltheory"
CATEGORIES = {
    "planets": "Planets: terrain, water, air, clouds, rocks, snow",
    "effects": "Weapons, shields, explosions, exhausts, travel effects, dust and storms",
    "rendering": "Exposure, shadows, haze, antialiasing: what the renderer does to every scene",
    "ships-stations": "Ships, stations, asteroids and gates",
    "interface": "Map, menus, HUD",
}
# The files whose changes on main make a category's pictures old.
SOURCES = {
    "planets": ["res/shader/**/*%s*" % n for n in ("planet", "terrain", "cloud", "atmosphere", "weather", "ocean")]
        + ["script/Modules/CelestialObjects/**", "script/Modules/Weather/**"],
    "effects": ["res/shader/fragment/effect/**", "script/Modules/Travel/**", "script/Modules/Weather/**"],
    "rendering": ["res/shader/fragment/filter/**", "res/shader/fragment/light/**", "script/Shared/Rendering/**", "script/Render/**"],
    "ships-stations": ["script/Shared/Generation/**", "script/Modules/Constructs/Managers/Generators/**", "res/shader/fragment/material/**"],
    "interface": ["script/UI/**", "res/shader/fragment/ui/**"],
}
INTRO = """# Pictures for pull requests and issues

Every picture a pull request, issue or comment shows lies on this one branch, `pr_media`. It holds no code and is
never merged into `main`. The tables say when a picture was taken and which commit of the game it shows; a `~` marks
a commit worked out afterwards from the date. **Changes since** counts the commits on `main` that touched that part of
the game after the picture: 0 is up to date, a high number means it is probably old and can be replaced.

- **Replacing** a picture is fine: use the same name. Links go by commit, so older pull requests keep the old one.
- **Adding or replacing**: `python3 media.py add <category>/<work> <PR> <game commit> name.jpg=path ...` prints the links.
- **Never force-push** and make no `pr-media/...` branches: the history keeps the older links alive.
"""


def git(*args, data=None, env=None, check=True):
    done = subprocess.run(["git", *args], input=data, capture_output=True, env={**os.environ, **(env or {})})
    if check and done.returncode:
        sys.exit("git %s: %s" % (args[0], done.stderr.decode()))
    return done if not check else done.stdout.decode().strip()


def read_rows(tip):
    shown = git("show", tip + ":media.tsv", check=False)
    lines = shown.stdout.decode().splitlines()[1:] if shown.returncode == 0 else []
    return {f[0]: f[1:4] for f in (line.split("\t") for line in lines) if len(f) >= 4}


def commit_link(commit):
    bare = commit.lstrip("~")
    return "%s[`%s`](%s/commit/%s)" % ("~" if commit != bare else "", bare, WEB, bare) if bare not in ("", "-") else "-"


def number_link(number):
    return "[#%s](%s/issues/%s)" % (number, WEB, number) if number.isdigit() else "-"


def changes_since(commit, category, known={}):
    """How many commits on main touched the category's files after `commit`; None when that can't be told."""
    key = (commit, category)
    if key not in known:
        paths = [":(glob,icase)" + p for p in SOURCES.get(category, [])]
        done = git("rev-list", "--count", "--no-merges", commit.lstrip("~") + "..origin/main", "--", *paths, check=False)
        known[key] = int(done.stdout) if paths and done.returncode == 0 else None
    return known[key]


def since(rows, paths):
    counts = sorted({c for c in (changes_since(rows[p][1], p.split("/")[0]) for p in paths) if c is not None})
    return "?" if not counts else str(counts[0]) if len(counts) == 1 else "%d to %d" % (counts[0], counts[-1])


def pages(rows):
    """The texts made from the rows: media.tsv, the overview, and a page of pictures for each work."""
    works = {}
    for path in sorted(rows):
        works.setdefault(path.rsplit("/", 1)[0], []).append(path)
    out = {"media.tsv": "picture\tdate\tgame commit\tPR\n" + "".join("\t".join([p, *rows[p]]) + "\n" for p in sorted(rows))}
    text = INTRO
    names = list(CATEGORIES) + sorted({w.split("/")[0] for w in works} - set(CATEGORIES))
    for category in names:
        text += "\n## %s\n\n%s\n\n| Work | Pictures | Newest | Oldest | Game commit (newest) | Changes since | PR |\n|---|---|---|---|---|---|---|\n" % (
            category, CATEGORIES.get(category, ""))
        mine = [w for w in works if w.split("/")[0] == category]
        for work in sorted(mine, key=lambda w: max(rows[p][0] for p in works[w]), reverse=True):
            paths = works[work]
            newest = max(paths, key=lambda p: rows[p][0])
            numbers = sorted({rows[p][2] for p in paths if rows[p][2].isdigit()}, key=int, reverse=True)
            text += "| [%s](%s) | %d | %s | %s | %s | %s | %s |\n" % (work.split("/", 1)[1], work, len(paths), rows[newest][0],
                min(rows[p][0] for p in paths), commit_link(rows[newest][1]), since(rows, paths), ", ".join(map(number_link, numbers)) or "-")
            page = "# %s\n\n| Picture | Taken | Game commit | Changes since | PR |\n|---|---|---|---|---|\n" % work
            for p in sorted(paths, key=lambda q: (rows[q][0], q), reverse=True):
                name = p.rsplit("/", 1)[1]
                page += "| [%s](%s)<br><img src=\"%s\" width=\"360\"> | %s | %s | %s | %s |\n" % (
                    name, name, name, rows[p][0], commit_link(rows[p][1]), since(rows, [p]), number_link(rows[p][2]))
            out[work + "/README.md"] = page
    out["README.md"] = text
    return out


def publish(change, message, gone=()):
    """Commits what `change(rows)` returns ({path: file}) on the branch's tip; again when someone else was faster."""
    for _ in range(5):
        git("fetch", "-q", "origin", "main")
        git("fetch", "-q", "origin", BRANCH)
        tip = git("rev-parse", "FETCH_HEAD")
        rows = read_rows(tip)
        files = change(rows)
        dead = [path for path in git("ls-tree", "-r", "--name-only", tip).splitlines() if path.startswith(tuple(gone))] if gone else []
        with tempfile.TemporaryDirectory() as folder:
            env = {"GIT_INDEX_FILE": os.path.join(folder, "index")}
            git("read-tree", tip, env=env)
            blobs = {path: git("hash-object", "-w", "--no-filters", source) for path, source in files.items()}
            blobs.update({path: git("hash-object", "-w", "--stdin", data=text.encode()) for path, text in pages(rows).items()})
            blobs["media.py"] = git("hash-object", "-w", "--no-filters", os.path.abspath(__file__))
            for path, blob in blobs.items():
                git("update-index", "--add", "--cacheinfo", "100644,%s,%s" % (blob, path), env=env)
            for path in dead:
                git("update-index", "--force-remove", path, env=env)
            tree = git("write-tree", env=env)
        sign = ["-S"] if git("config", "--get", "commit.gpgsign", check=False).stdout.strip() == b"true" else []
        commit = git("commit-tree", *sign, tree, "-p", tip, "-m", message)
        if git("push", "-q", "origin", commit + ":refs/heads/" + BRANCH, check=False).returncode == 0:
            return commit
    sys.exit("could not push to " + BRANCH)


def drop(work):
    folder = work.strip("/") + "/"
    if folder.count("/") != 2:
        sys.exit("the folder is <category>/<work>")

    def change(rows):
        for path in [path for path in rows if path.startswith(folder)]:
            del rows[path]
        return {}

    print(publish(change, "docs: take %s off, it shows no finished work" % folder[:-1], [folder]))


def add(work, number, game, *pairs):
    parts = work.strip("/").split("/")
    if len(parts) != 2 or parts[0] not in CATEGORIES:
        sys.exit("the folder is <category>/<work>, the category one of: " + ", ".join(CATEGORIES))
    number = number.lstrip("#")
    if not number.isdigit() or not pairs:
        sys.exit(__doc__)
    kind = subprocess.run(["gh", "api", "repos/Limit-Theory-Redux/ltheory/issues/" + number, "--jq", ".pull_request != null"], capture_output=True, text=True)
    if kind.returncode == 0 and kind.stdout.strip() == "false":
        sys.exit("#%s is an issue: only pictures of finished code go here, with their pull request's number" % number)
    game = git("rev-parse", "--short=9", game + "^{commit}")
    files = {"/".join(parts + [name]): source for name, source in (pair.split("=", 1) for pair in pairs)}
    for path, source in files.items():
        if path.count("/") != 2 or not os.path.isfile(source):
            sys.exit("not a file, or a name with a folder in it: %s=%s" % (path, source))

    def change(rows):
        rows.update({path: [datetime.date.today().isoformat(), game, number] for path in files})
        return files

    commit = publish(change, "docs: pictures of %s for #%s" % (work, number))
    for path in files:
        print("%s/%s/%s" % (RAW, commit, path))


if __name__ == "__main__":
    if len(sys.argv) >= 6 and sys.argv[1] == "add":
        add(*sys.argv[2:])
    elif len(sys.argv) == 3 and sys.argv[1] == "drop":
        drop(sys.argv[2])
    elif sys.argv[1:] == ["index"]:
        print(publish(lambda rows: {}, "docs: the overview pages again"))
    else:
        sys.exit(__doc__)
