"""A contact sheet of the planet types: one Planet Showcase capture per type
(`LTR_PLANET_TYPE`), tiled with the type's name under each.

    python tools/render_validation/planet_sheet.py [--out sheet.png] [--seed 3] [--res 256] [type...]

With no types, every type in script/Enums/Gen.lua. Each capture is the
PlanetTest state at `--frame` (40), `--size` (640x360), with maps `--res`
across (the game's own size if not given; 256 is quick on a software renderer); its GPU time (the
CAPTURE log line's gpu_ms) is printed and written under the tile. Captures
and logs go to target/render_validation/planets/. Set MERIDIAN_EXE to run a
build other than target/debug/meridian (bin/meridian, say); under Linux
without a display it runs under xvfb-run.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import launch

WORKDIR = Path(__file__).resolve().parents[2]
TYPES_RE = re.compile(r'^\s*(\w+)\s*=\s*"(\w+)"', re.M)
GPU_RE = re.compile(r"CAPTURE .*?gpu_ms=([\d.]+)")


def planet_types():
    """The values of Enums.Gen.PlanetTypes, in the order they are declared."""
    src = (WORKDIR / "script" / "Enums" / "Gen.lua").read_text(encoding="utf-8")
    block = src.split("Enums.Gen.PlanetTypes = {", 1)[1].split("}", 1)[0]
    return [value for _, value in TYPES_RE.findall(block)]


def capture(exe, planet_type, args, out_dir):
    """Capture one type; returns (png path or None, gpu ms or None)."""
    png = out_dir / f"{planet_type}.png"
    png.unlink(missing_ok=True)
    env = os.environ.copy()
    env.update({
        "LTR_PLANET_TYPE": planet_type,
        "MERIDIAN_CAPTURE": str(png),
        "MERIDIAN_CAPTURE_SEED": str(args.seed),
        "MERIDIAN_CAPTURE_FRAME": str(args.frame),
        "MERIDIAN_CAPTURE_SIZE": args.size,
    })
    if args.res:
        env["LTR_PLANET_RES"] = str(args.res)
    launch.prepare_env(env, "wgpu")
    cmd = [str(exe), "-e", "./script/Main.lua", "PlanetTest"]
    if sys.platform.startswith("linux") and not os.environ.get("DISPLAY") and shutil.which("xvfb-run"):
        cmd = ["xvfb-run", "-a", *cmd]
    log_path = out_dir / f"{planet_type}.log"
    with log_path.open("w", encoding="utf-8") as log:
        proc = subprocess.Popen(cmd, cwd=WORKDIR, env=env, stdout=log, stderr=subprocess.STDOUT,
                                **launch.POPEN_GROUP)
        try:
            proc.wait(timeout=args.timeout)
        except subprocess.TimeoutExpired:
            launch.kill_tree(proc)
            print(f"{planet_type}: timed out after {args.timeout:.0f} s", file=sys.stderr)
    match = GPU_RE.search(log_path.read_text(encoding="utf-8", errors="replace"))
    gpu = float(match.group(1)) if match else None
    return (png if png.exists() else None), gpu


def sheet(tiles, out, columns):
    """Tile (name, png, gpu ms) entries, each labelled under its image."""
    from PIL import Image, ImageDraw

    images = [(name, Image.open(png).convert("RGB") if png else None, gpu) for name, png, gpu in tiles]
    w, h = next((im.size for _, im, _ in images if im), (640, 360))
    label = 28
    rows = (len(images) + columns - 1) // columns
    out_im = Image.new("RGB", (columns * w, rows * (h + label)), (12, 12, 14))
    draw = ImageDraw.Draw(out_im)
    for i, (name, im, gpu) in enumerate(images):
        x, y = (i % columns) * w, (i // columns) * (h + label)
        if im:
            out_im.paste(im.resize((w, h)), (x, y))
        else:
            draw.text((x + 10, y + h // 2), "no capture", fill=(200, 200, 200))
        text = name if gpu is None else f"{name}   gpu {gpu:.1f} ms"
        draw.text((x + 10, y + h + 8), text, fill=(230, 230, 230))
    out_im.save(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n", 1)[0])
    parser.add_argument("types", nargs="*", help="planet types (default: all)")
    parser.add_argument("--out", default=str(WORKDIR / "target" / "render_validation" / "planets.png"))
    parser.add_argument("--seed", type=int, default=3)
    parser.add_argument("--frame", type=int, default=40)
    parser.add_argument("--size", default="640x360")
    parser.add_argument("--res", type=int, default=0, help="face size of the planet's maps")
    parser.add_argument("--columns", type=int, default=4)
    parser.add_argument("--timeout", type=float, default=900.0)
    args = parser.parse_args()

    known = planet_types()
    types = args.types or known
    unknown = [t for t in types if t not in known]
    if unknown:
        sys.exit(f"not planet types: {', '.join(unknown)} (known: {', '.join(known)})")
    exe = launch.exe(Path(os.environ.get("CARGO_TARGET_DIR", WORKDIR / "target")))
    out_dir = WORKDIR / "target" / "render_validation" / "planets"
    out_dir.mkdir(parents=True, exist_ok=True)
    tiles = []
    for planet_type in types:
        png, gpu = capture(exe, planet_type, args, out_dir)
        print(f"{planet_type}: {'ok' if png else 'FAILED'}" + ("" if gpu is None else f", gpu {gpu:.1f} ms"))
        tiles.append((planet_type, png, gpu))
    sheet(tiles, args.out, args.columns)
    print(f"wrote {args.out}")
    return 0 if all(png for _, png, _ in tiles) else 1


if __name__ == "__main__":
    sys.exit(main())
