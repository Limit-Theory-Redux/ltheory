#!/usr/bin/env python3
"""Drives a running game from the command line (doc/script/hot-reload.md).

Start the game once, with a folder for the commands, and leave it running:

    LTHEORY_DEV_DIR=/some/folder ltr DevIdle

Then, with the same LTHEORY_DEV_DIR (or --dir):

    ltr_dev.py run Core/KindMarkersTest         run a test app with the scripts as they are now: its log, its exit code
    ltr_dev.py eval -c 'return Dev.app()'       run Lua in the game and print what it prints and returns
    ltr_dev.py eval probe.lua                   the same from a file ("-": standard input)
    ltr_dev.py reload                           put saved scripts in now and say what came of it
    ltr_dev.py screenshot shot.png              the picture of the last frame
    ltr_dev.py check                            check this way of running with scratch apps
    ltr_dev.py quit                             end the game

A command that fails in the game ends with exit code 1, one without an answer in time with 124.
"""

import argparse
import itertools
import os
import re
import signal
import sys
import time
from pathlib import Path

NUMBERS = itertools.count()
# Seconds the whole of `check` may take.
CHECK_S = 90


def lua_string(text: str) -> str:
    """A Lua string literal with this text."""
    escaped = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r")
    return f'"{escaped}"'


def ask(folder: Path, text: str, timeout: float) -> tuple[bool | None, str]:
    """Hands Lua to the game and waits for its answer: whether it went well (None: no answer), and what it printed."""
    name = f"cmd-{time.time_ns()}-{os.getpid()}-{next(NUMBERS)}"
    script, answer = folder / f"{name}.lua", folder / f"{name}.out"
    # The game reads "*.lua" as soon as it is there: it gets its name once it is whole.
    part = folder / f"{name}.part"
    part.write_text(text, encoding="utf-8")
    part.rename(script)
    deadline = time.monotonic() + timeout
    try:
        while not answer.exists():
            if time.monotonic() > deadline:
                taken = not script.exists()
                why = "still at it, or gone" if taken else "no game reads this folder"
                return None, f"no answer in {timeout:g} s: {why}"
            time.sleep(0.02)
    finally:
        # A command nobody waits for any more isn't left for the next game.
        script.unlink(missing_ok=True)
    lines = answer.read_text(encoding="utf-8", errors="replace").rstrip("\n").split("\n")
    answer.unlink()
    return lines[-1].startswith("-- ok"), "\n".join(lines[:-1])


def run_command(app: str, timeout: float, env: list[str]) -> str:
    pairs = []
    for item in env:
        key, _, value = item.partition("=")
        pairs.append(f"[{lua_string(key)}] = {lua_string(value)}")
    options = f"{{ timeout = {timeout:g}, env = {{ {', '.join(pairs)} }} }}"
    return (
        f"local code, log = Dev.runApp({lua_string(app)}, {options})\n"
        "for _, line in ipairs(log) do print(line) end\n"
        "return code\n"
    )


def exit_code(output: str) -> int:
    """The exit code an app's run returned: the last line."""
    last = output.rsplit("\n", 1)[-1]
    return int(last) if re.fullmatch(r"-?\d+", last) else 1


SCRATCH_APP = """
local Application = require("States.Application")
local Lib = require("DevScratch.Lib")
local App = Subclass("DevScratchApp", Application)
rawset(_G, "DevScratchGlobal", (rawget(_G, "DevScratchGlobal") or 0) + 1)
function App:onInit()
    self.frames = 0
    EventBus:subscribe(Event.PreSim, self, function() self.frames = self.frames + 1 end)
end
function App:onPreRender()
    if self.frames < 3 then return end
    local file = io.open(os.getenv("DEV_SCRATCH_OUT"), "wb")
    file:write(Lib.version, " ", DevScratchGlobal)
    file:close()
    self:quit(Lib.code)
end
return App
"""


class NoAnswer(Exception):
    """The game doesn't answer: the rest of a check has no sense."""


def check(folder: Path) -> bool:
    """Runs a scratch app, edits it, runs it again in the same process, and makes it fail."""
    deadline = time.monotonic() + CHECK_S
    scripts = folder / "scratch"
    apps = scripts / "States" / "App"
    lib = scripts / "DevScratch" / "Lib.lua"
    written = folder / "scratch.txt"
    apps.mkdir(parents=True, exist_ok=True)
    lib.parent.mkdir(exist_ok=True)
    (apps / "DevScratchApp.lua").write_text(SCRATCH_APP, encoding="utf-8")
    (apps / "DevScratchBroken.lua").write_text("local App = \n", encoding="utf-8")
    path = lua_string(f"{scripts.resolve().as_posix()}/?.lua;")
    failed = []

    def expect(what: str, got: object, wanted: object) -> None:
        print(f"{'ok  ' if got == wanted else 'FAIL'} {what}" + ("" if got == wanted else f": {got!r}, not {wanted!r}"))
        if got != wanted:
            failed.append(what)

    def tell(text: str) -> tuple[bool, str]:
        ok, output = ask(folder, text, max(0, deadline - time.monotonic()))
        if ok is None:
            raise NoAnswer(output)
        return ok, output

    def run(app: str) -> int:
        written.unlink(missing_ok=True)
        ok, output = tell(run_command(app, 30, [f"DEV_SCRATCH_OUT={written.resolve()}"]))
        return exit_code(output) if ok else -1

    add_path = f"local p = {path}\nif not package.path:find(p, 1, true) then package.path = p .. package.path end\n"
    ok, output = tell(add_path + "print('said')\nreturn 1 + 1")
    expect("a command's output", (ok, output), (True, "said\n2"))
    expect("a command that fails", tell("error('no')")[0], False)
    expect("a command that isn't Lua", tell("local = 1")[0], False)

    seconds = []
    for version, code in ((1, 0), (2, 0), (3, 7)):
        lib.write_text(f"return {{ version = {version}, code = {code} }}\n", encoding="utf-8")
        began = time.monotonic()
        expect(f"run {version}: the exit code", run("DevScratchApp"), code)
        seconds.append(time.monotonic() - began)
        text = written.read_text(encoding="utf-8") if written.exists() else None
        expect(f"run {version}: the new code, from a clean start", text, f"{version} 1")
    expect("an app that doesn't load ends with an error", run("DevScratchBroken") != 0, True)
    expect("the game goes on after it", tell("return 'here'"), (True, "here"))
    print("seconds a run took: " + ", ".join(f"{s:.2f}" for s in seconds))
    return not failed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", default=os.environ.get("LTHEORY_DEV_DIR"), help="the game's LTHEORY_DEV_DIR")
    commands = parser.add_subparsers(dest="command", required=True)
    p = commands.add_parser("run", help="run an app and wait for its end")
    p.add_argument("app")
    p.add_argument("--timeout", type=float, default=120, help="seconds the app may run")
    p.add_argument("--env", action="append", default=[], metavar="NAME=VALUE", help="as the scripts see it")
    p = commands.add_parser("eval", help="run Lua in the game")
    p.add_argument("file", nargs="?", default="-")
    p.add_argument("-c", dest="code", help="the Lua itself")
    p.add_argument("--timeout", type=float, default=60)
    p = commands.add_parser("screenshot", help="save the last frame")
    p.add_argument("path", type=Path)
    for name in ("reload", "check", "quit"):
        commands.add_parser(name)
    args = parser.parse_args()

    if not args.dir or not Path(args.dir).is_dir():
        parser.error("no command folder: set LTHEORY_DEV_DIR as for the game, or --dir")
    folder = Path(args.dir)

    if args.command == "check":
        try:
            return 0 if check(folder) else 1
        except NoAnswer as e:
            print(e, file=sys.stderr)
            return 124
    timeout = 60.0
    if args.command == "run":
        # Another command's app may have to end first.
        timeout = args.timeout + 60
        text = run_command(args.app, args.timeout, args.env)
    elif args.command == "eval":
        timeout = args.timeout
        if args.code is not None:
            text = args.code
        else:
            text = sys.stdin.read() if args.file == "-" else Path(args.file).read_text(encoding="utf-8")
    elif args.command == "screenshot":
        text = f"return Dev.screenshot({lua_string(args.path.resolve().as_posix())})"
    elif args.command == "reload":
        text = "return Dev.reload()"
    else:
        text = "Dev.quit()"

    ok, output = ask(folder, text, timeout)
    if output:
        print(output, file=sys.stdout if ok else sys.stderr)
    if ok is None:
        return 124
    if not ok:
        return 1
    if args.command == "run":
        return exit_code(output) & 0xFF
    if args.command == "reload" and "FAILED " in output:
        return 1
    return 0


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    sys.exit(main())
