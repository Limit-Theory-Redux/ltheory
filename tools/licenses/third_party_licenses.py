#!/usr/bin/env python3
"""Writes the license texts of the libraries compiled into the game's binaries.

Most of their licenses ask for their copyright and license text to go with every copy. The libraries are the crates the
`ltr` and `phx` packages link for one platform, and the C sources a crate builds in (the `-src` crates, such as
LuaJIT's). Crates used only by tests, build scripts and macros are left out: no code of theirs is in the binaries.

  python3 tools/licenses/third_party_licenses.py <output file> [--target <triple>]    default: this machine's platform
"""
import argparse
import json
import re
import subprocess
from pathlib import Path

ROOTS = ("ltr", "phx")
LICENSE_FILE = re.compile(r"(licen[sc]e|copying|copyright|notice|unlicense)", re.IGNORECASE)
CODE_SUFFIXES = {".rs", ".c", ".h", ".cpp", ".py", ".sh", ".toml", ".json", ".yml", ".yaml", ".lua"}
RULE = "=" * 100


def run(*command):
    return subprocess.run(command, check=True, stdout=subprocess.PIPE).stdout.decode("utf-8")


def host():
    return re.search(r"^host: (\S+)$", run("rustc", "-vV"), re.MULTILINE).group(1)


def is_macro(package):
    return any("proc-macro" in target["kind"] for target in package["targets"])


def linked_packages(metadata):
    """The packages from outside this repository whose code ends up in the binaries."""
    packages = {package["id"]: package for package in metadata["packages"]}
    nodes = {node["id"]: node for node in metadata["resolve"]["nodes"]}
    members = set(metadata["workspace_members"])
    open_ids = [id for id in members if packages[id]["name"] in ROOTS]
    if len(open_ids) != len(ROOTS):
        raise SystemExit(f"third_party_licenses: expected the packages {', '.join(ROOTS)} in this workspace")
    seen = set(open_ids)
    while open_ids:
        for dep in nodes[open_ids.pop()]["deps"]:
            package = packages[dep["pkg"]]
            kinds = {kind["kind"] for kind in dep["dep_kinds"]}
            linked = None in kinds or ("build" in kinds and package["name"].endswith("-src"))
            if linked and not is_macro(package) and package["id"] not in seen:
                seen.add(package["id"])
                open_ids.append(package["id"])
    return sorted((packages[id] for id in seen - members), key=lambda p: (p["name"], p["version"]))


def license_texts(package):
    """The license files in the package's folder and the two levels below it."""
    folder = Path(package["manifest_path"]).parent
    files = [f for pattern in ("*", "*/*", "*/*/*") for f in sorted(folder.glob(pattern))]
    texts = []
    for file in files:
        if LICENSE_FILE.search(file.name) and file.suffix.lower() not in CODE_SUFFIXES and file.is_file():
            text = file.read_text(encoding="utf-8", errors="replace").replace("\r\n", "\n").strip()
            if text and text not in texts:
                texts.append(text)
    return texts


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("output", type=Path)
    parser.add_argument("--target", default=None)
    args = parser.parse_args()
    target = args.target or host()
    packages = linked_packages(json.loads(run(
        "cargo", "metadata", "--format-version", "1", "--locked", "--filter-platform", target)))

    users = {}  # a license text -> the packages that carry it
    without = []
    lines = [
        "Libraries compiled into Limit Theory Redux",
        "",
        "Each stays under its own license. Their license texts follow the list.",
        "",
    ]
    for package in packages:
        name = f"{package['name']} {package['version']}"
        lines.append(f"  {name}: {package['license'] or 'see its license text'}, {package['repository'] or 'crates.io'}")
        texts = license_texts(package)
        for text in texts:
            users.setdefault(text, []).append(name)
        if not texts:
            without.append((name, package))
    lines += ["  The Rust standard library: MIT OR Apache-2.0, https://github.com/rust-lang/rust", ""]
    if without:
        lines += [RULE, "These come without a license text of their own; their authors, as they name them:", ""]
        for name, package in without:
            lines.append(f"  {name}: {package['license']}, {', '.join(package['authors']) or 'no authors named'}")
        lines.append("")
    for text, names in users.items():
        lines += [RULE, ", ".join(names), RULE, "", text, ""]

    args.output.write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"third_party_licenses: {len(packages)} libraries for {target}, {len(users)} license texts, "
          f"{len(without)} without one -> {args.output}")


if __name__ == "__main__":
    main()
