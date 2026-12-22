#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""
Meridian TOML Data Editor — local web editor for res/data/*.toml.

Usage:
    uv run tools/data-editor.py [--port 8787] [--no-open]

Features:
  - Comment-preserving surgical edits for items.toml, modules.toml, recipes.toml, weapons.toml
  - Auto-assigns next free permanent IDs and updates footer counters
  - Raw TOML tab with tomllib syntax validation for all 11 res/data/*.toml files
  - One-click validation via `luajit tools/data-check.lua` and `luajit tools/weapon-duel-sim.lua`
"""

from __future__ import annotations

import argparse
import http.server
import json
import os
import re
import secrets
import socketserver
import subprocess
import sys
import urllib.parse
import webbrowser
from pathlib import Path
from typing import Any

try:
    import tomllib
except ModuleNotFoundError:
    try:
        import tomli as tomllib  # type: ignore[no-redef]
    except ModuleNotFoundError:
        sys.exit(
            "Error: Python 3.11+ (tomllib) is required. Run with:\n"
            "  uv run tools/data-editor.py"
        )

REPO_ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = REPO_ROOT / "res" / "data"
UI_DIR = Path(__file__).resolve().parent / "data-editor"


# ---------------------------------------------------------------------------
# TOML formatting helpers (idiomatic Meridian style)
# ---------------------------------------------------------------------------

def toml_str(val: str) -> str:
    escaped = (
        val.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\t", "\\t")
    )
    return f'"{escaped}"'


def toml_val(val: Any) -> str:
    if isinstance(val, bool):
        return "true" if val else "false"
    if isinstance(val, int):
        return str(val)
    if isinstance(val, float):
        if val == int(val):
            return f"{val:.1f}"
        return f"{val:g}"
    if isinstance(val, str):
        return toml_str(val)
    if isinstance(val, list):
        return "[" + ", ".join(toml_val(x) for x in val) + "]"
    if isinstance(val, dict):
        parts = [f"{k} = {toml_val(v)}" for k, v in val.items()]
        return "{ " + ", ".join(parts) + " }"
    return toml_str(str(val))


def format_item_block(d: dict[str, Any]) -> str:
    lines = [
        "[[item]]",
        f"id = {int(d['id'])}",
        f"name = {toml_str(str(d['name']))}",
        f"group = {toml_str(str(d['group']))}",
        f"mass = {toml_val(d.get('mass', 0))}",
    ]
    vol = d.get("volume")
    if vol is not None and vol != "":
        lines.append(f"volume = {toml_val(float(vol))}")
    price = d.get("price")
    if price is not None and price != "" and float(price) > 0:
        p = int(price) if float(price) == int(float(price)) else float(price)
        lines.append(f"price = {p}")
    desc = (d.get("description") or "").strip()
    if desc:
        lines.append(f"description = {toml_str(desc)}")
    return "\n".join(lines) + "\n"


def format_module_block(d: dict[str, Any]) -> str:
    lines = [
        "[[module]]",
        f"id = {int(d['id'])}",
        f"name = {toml_str(str(d['name']))}",
        f"item = {toml_str(str(d['item']))}",
        f"slot = {toml_str(str(d['slot']))}",
    ]
    ordered_opt = [
        "class", "size", "weapon", "line", "rank", "pattern",
        "prize", "blackMarket", "description",
    ]
    for k in ordered_opt:
        v = d.get(k)
        if v is None or v == "" or v is False:
            continue
        lines.append(f"{k} = {toml_val(v)}")

    effects = d.get("effects") or {}
    if isinstance(effects, dict):
        add = effects.get("add")
        if isinstance(add, dict) and add:
            lines.append(f"effects.add = {toml_val(add)}")
        scale = effects.get("scale")
        if isinstance(scale, dict) and scale:
            lines.append(f"effects.scale = {toml_val(scale)}")

    tool = d.get("tool")
    if isinstance(tool, dict) and tool:
        lines.append(f"tool = {toml_val(tool)}")

    ability = d.get("ability")
    if isinstance(ability, dict) and ability:
        lines.append(f"ability = {toml_val(ability)}")

    # Preserve any extra unknown keys cleanly
    known = set(ordered_opt) | {"id", "name", "item", "slot", "effects", "tool", "ability"}
    for k, v in d.items():
        if k not in known and v is not None and v != "":
            lines.append(f"{k} = {toml_val(v)}")

    return "\n".join(lines) + "\n"


def format_recipe_block(d: dict[str, Any]) -> str:
    lines = [
        "[[recipe]]",
        f"id = {int(d['id'])}",
        f"name = {toml_str(str(d['name']))}",
        f"class = {toml_str(str(d['class']))}",
        f"duration = {toml_val(d.get('duration', 10))}",
    ]
    for opt in ("stationClass", "profession", "rank", "unlockedByDefault"):
        v = d.get(opt)
        if v is not None and v != "":
            lines.append(f"{opt} = {toml_val(v)}")

    inputs = d.get("inputs") or []
    if not inputs:
        lines.append("inputs = []")
    else:
        lines.append("inputs = [")
        for inp in inputs:
            lines.append(f"    {{ item = {toml_str(str(inp['item']))}, count = {int(inp['count'])} }},")
        lines.append("]")

    outputs = d.get("outputs") or []
    if not outputs:
        lines.append("outputs = []")
    else:
        lines.append("outputs = [")
        for out in outputs:
            lines.append(f"    {{ item = {toml_str(str(out['item']))}, count = {int(out['count'])} }},")
        lines.append("]")

    known = {"id", "name", "class", "duration", "inputs", "outputs",
             "stationClass", "profession", "rank", "unlockedByDefault"}
    for k, v in d.items():
        if k not in known and v is not None and v != "":
            lines.append(f"{k} = {toml_val(v)}")

    return "\n".join(lines) + "\n"


def format_hull_block(d: dict[str, Any]) -> str:
    lines = [
        "[[hull]]",
        f"id = {int(d['id'])}",
        f"name = {toml_str(str(d['name']))}",
        f"class = {toml_str(str(d.get('class', 'S')))}",
    ]
    if d.get("role"):
        lines.append(f"role = {toml_str(str(d['role']))}")
    if d.get("description"):
        lines.append(f"description = {toml_str(str(d['description']))}")
    lines.append(f"item = {toml_str(str(d['item']))}")
    lines.append(f"moduleSlots = {int(d.get('moduleSlots', 3))}")
    for opt_int in ("auxiliarySlots", "keystoneSlots", "cargoCapacity"):
        v = d.get(opt_int)
        if v is not None and v != "" and int(v) > 0:
            lines.append(f"{opt_int} = {int(v)}")
    bonuses = d.get("bonuses")
    if isinstance(bonuses, dict) and bonuses:
        clean_b = {k: v for k, v in bonuses.items() if v is not None and v != ""}
        if clean_b:
            lines.append(f"bonuses = {toml_val(clean_b)}")
    for flag in ("lanceFrame", "planetFrame"):
        if d.get(flag) is True:
            lines.append(f"{flag} = true")
    lines.append(f"scale = {toml_val(d.get('scale', 0.015))}")
    if isinstance(d.get("stats"), dict):
        clean_s = {k: v for k, v in d["stats"].items() if v is not None and v != ""}
        lines.append(f"stats = {toml_val(clean_s)}")
    if isinstance(d.get("capacitor"), dict):
        clean_c = {k: v for k, v in d["capacitor"].items() if v is not None and v != ""}
        lines.append(f"capacitor = {toml_val(clean_c)}")
    sockets = d.get("sockets") or []
    if not sockets:
        lines.append("sockets = []")
    else:
        lines.append("sockets = [")
        for s in sockets:
            lines.append(f"    {toml_val(s)},")
        lines.append("]")
    known = {
        "id", "name", "class", "role", "description", "item",
        "moduleSlots", "auxiliarySlots", "keystoneSlots", "cargoCapacity",
        "bonuses", "lanceFrame", "planetFrame", "scale",
        "stats", "capacitor", "sockets",
    }
    for k, v in d.items():
        if k not in known and v is not None and v != "":
            lines.append(f"{k} = {toml_val(v)}")
    return "\n".join(lines) + "\n"


def _toml_key(k: str) -> str:
    return k if re.match(r"^[A-Za-z0-9_-]+$", k) else toml_str(k)


def _is_array_of_tables(val: Any) -> bool:
    return isinstance(val, list) and len(val) > 0 and all(isinstance(x, dict) for x in val)


def _is_compact_inline_table(d: dict[str, Any]) -> bool:
    if not d:
        return True
    if len(d) > 6:
        return False
    return all(not isinstance(v, (dict, list)) for v in d.values())


def serialize_toml_doc(doc: dict[str, Any], existing_text: str = "") -> str:
    """Serialize a parsed TOML dict back to clean, idiomatic TOML, preserving leading header comments."""
    header_lines: list[str] = []
    for line in existing_text.splitlines():
        if line.startswith("#") or line.strip() == "":
            header_lines.append(line)
        else:
            break
    while header_lines and header_lines[-1].strip() == "":
        header_lines.pop()

    out: list[str] = []
    if header_lines:
        out.extend(header_lines)
        out.append("")

    def emit_table(tbl: dict[str, Any], path: list[str]) -> None:
        scalars: list[tuple[str, Any]] = []
        subtables: list[tuple[str, dict[str, Any]]] = []
        aot_lists: list[tuple[str, list[dict[str, Any]]]] = []
        for k, v in tbl.items():
            if v is None:
                continue
            if isinstance(v, dict):
                # Keep small flat dicts (like npcs/security/time/interval) inline inside a section
                if path and _is_compact_inline_table(v) and k not in ("levels", "roles", "archetypes", "composition"):
                    scalars.append((k, v))
                else:
                    subtables.append((k, v))
            elif _is_array_of_tables(v):
                # Keep drop/ore lists as multiline inline-table arrays; big object lists as [[array]]
                if k in ("drops", "ores", "inputs", "outputs", "loot", "pool"):
                    scalars.append((k, v))
                else:
                    aot_lists.append((k, v))
            else:
                scalars.append((k, v))

        if path and (scalars or (not subtables and not aot_lists)):
            out.append("[" + ".".join(_toml_key(p) for p in path) + "]")
        for k, v in scalars:
            if _is_array_of_tables(v):
                out.append(f"{_toml_key(k)} = [")
                for row in v:
                    out.append(f"    {toml_val(row)},")
                out.append("]")
            else:
                out.append(f"{_toml_key(k)} = {toml_val(v)}")
        if path and scalars:
            out.append("")

        for k, items_list in aot_lists:
            hdr = "[[" + ".".join(_toml_key(p) for p in [*path, k]) + "]]"
            for row in items_list:
                out.append(hdr)
                for rk, rv in row.items():
                    if rv is not None:
                        out.append(f"{_toml_key(rk)} = {toml_val(rv)}")
                out.append("")

        for k, sub in subtables:
            emit_table(sub, [*path, k])

    emit_table(doc, [])
    text = "\n".join(out).rstrip() + "\n"
    tomllib.loads(text)
    return text


# ---------------------------------------------------------------------------
# Comment-preserving surgical block updater
# ---------------------------------------------------------------------------

def next_free_id(entries: list[dict[str, Any]], raw_text: str, kind: str) -> int:
    max_id = max((int(e.get("id", 0)) for e in entries), default=0)
    m = re.search(rf"#\s*The next free {kind} id:\s*(\d+)", raw_text)
    footer_id = int(m.group(1)) if m else 1
    return max(max_id + 1, footer_id)


def update_footer_id(text: str, kind: str, new_next_id: int) -> str:
    pattern = re.compile(rf"(#\s*The next free {kind} id:\s*)(\d+)")
    if pattern.search(text):
        return pattern.sub(rf"\g<1>{new_next_id}", text)
    return text.rstrip() + f"\n\n# The next free {kind} id: {new_next_id}\n"


def surgical_upsert_array_table(
    path: Path,
    header_tag: str,
    kind: str,
    entry_id: int,
    new_block: str,
) -> None:
    """Replace the [[header_tag]] block matching `id = entry_id`, or append before footer."""
    text = path.read_text(encoding="utf-8")
    # Match each [[header_tag]] block up to the next [[header_tag]], section banner `# ---`,
    # or `# The next free ...` footer, or EOF.
    block_re = re.compile(
        rf"(^\[\[{re.escape(header_tag)}\]\]\n.*?)(?=^\[\[{re.escape(header_tag)}\]\]|^# ---|^# The next free|\Z)",
        re.MULTILINE | re.DOTALL,
    )
    id_re = re.compile(rf"^id\s*=\s*{entry_id}\b", re.MULTILINE)

    replaced = False
    for m in block_re.finditer(text):
        chunk = m.group(1)
        if id_re.search(chunk):
            # Preserve trailing blank lines that separated this block from the next
            trailing_nl = "\n" if chunk.endswith("\n\n") else ""
            updated = text[: m.start(1)] + new_block + trailing_nl + text[m.end(1) :]
            replaced = True
            break

    if not replaced:
        footer_re = re.compile(rf"\n*#\s*The next free {kind} id:\s*\d+\s*\Z")
        fm = footer_re.search(text)
        if fm:
            body = text[: fm.start()].rstrip()
            updated = body + "\n\n" + new_block + f"\n# The next free {kind} id: {entry_id + 1}\n"
        else:
            updated = text.rstrip() + "\n\n" + new_block
    else:
        # Ensure footer stays >= entry_id + 1
        cur_data = tomllib.loads(updated)
        arr = cur_data.get(header_tag, [])
        n_id = next_free_id(arr, updated, kind)
        updated = update_footer_id(updated, kind, n_id)

    # Validate before writing
    tomllib.loads(updated)
    path.write_text(updated, encoding="utf-8")


def surgical_update_weapon_class(path: Path, class_key: str, fields: dict[str, Any]) -> None:
    text = path.read_text(encoding="utf-8")
    sec_re = re.compile(
        rf"(^\[classes\.{re.escape(class_key)}\]\n.*?)(?=^\[|\Z)",
        re.MULTILINE | re.DOTALL,
    )
    m = sec_re.search(text)
    if not m:
        raise ValueError(f"Weapon class [classes.{class_key}] not found")

    lines = [f"[classes.{class_key}]"]
    order = [
        "label", "description", "optimal_m", "falloff_m", "tracking",
        "shield_mult", "armor_mult", "guided", "anti_swarm",
    ]
    for k in order:
        if k in fields and fields[k] is not None:
            lines.append(f"{k:<11} = {toml_val(fields[k])}")
    for k, v in fields.items():
        if k not in order and v is not None:
            lines.append(f"{k:<11} = {toml_val(v)}")

    new_sec = "\n".join(lines) + "\n\n"
    updated = text[: m.start(1)] + new_sec + text[m.end(1) :]
    tomllib.loads(updated)
    path.write_text(updated, encoding="utf-8")


CASCADE_FILES = (
    "modules.toml",
    "recipes.toml",
    "hulls.toml",
    "ores.toml",
    "loot.toml",
    "salvage.toml",
    "zones.toml",
)

STRUCTURED_DOC_FILES = (
    "loot.toml",
    "ores.toml",
    "zones.toml",
    "salvage.toml",
    "missions.toml",
    "npcs.toml",
    "professions.toml",
)


def _replace_toml_string_in_line(line: str, old_lit: str, new_lit: str) -> tuple[str, int]:
    """Replace exact TOML double-quoted string literals on a line without touching comments."""
    out: list[str] = []
    i = 0
    n = len(line)
    hits = 0
    while i < n:
        ch = line[i]
        if ch == "#":
            out.append(line[i:])
            break
        if ch == '"':
            j = i + 1
            while j < n:
                if line[j] == "\\" and j + 1 < n:
                    j += 2
                elif line[j] == '"':
                    j += 1
                    break
                else:
                    j += 1
            lit = line[i:j]
            if lit == old_lit:
                out.append(new_lit)
                hits += 1
            else:
                out.append(lit)
            i = j
        else:
            out.append(ch)
            i += 1
    return "".join(out), hits


def cascade_item_rename(old_name: str, new_name: str) -> dict[str, int]:
    """SQL-style ON UPDATE CASCADE: update exact string references to old_name across res/data/*.toml."""
    if not old_name or not new_name or old_name == new_name:
        return {}
    old_lit = toml_str(old_name)
    new_lit = toml_str(new_name)
    touched: dict[str, int] = {}
    for fname in CASCADE_FILES:
        path = DATA_DIR / fname
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        if old_lit not in text:
            continue
        total_hits = 0
        new_lines: list[str] = []
        for line in text.splitlines(keepends=True):
            updated_line, hits = _replace_toml_string_in_line(line, old_lit, new_lit)
            total_hits += hits
            new_lines.append(updated_line)
        if total_hits > 0:
            updated = "".join(new_lines)
            tomllib.loads(updated)
            path.write_text(updated, encoding="utf-8")
            touched[fname] = total_hits
    return touched


# ---------------------------------------------------------------------------
# Data loader & validator
# ---------------------------------------------------------------------------

def load_all_data() -> dict[str, Any]:
    files = sorted(p.name for p in DATA_DIR.glob("*.toml"))
    items_raw = (DATA_DIR / "items.toml").read_text(encoding="utf-8")
    modules_raw = (DATA_DIR / "modules.toml").read_text(encoding="utf-8")
    recipes_raw = (DATA_DIR / "recipes.toml").read_text(encoding="utf-8")
    weapons_raw = (DATA_DIR / "weapons.toml").read_text(encoding="utf-8")
    hulls_path = DATA_DIR / "hulls.toml"
    hulls_raw = hulls_path.read_text(encoding="utf-8") if hulls_path.is_file() else ""

    items_doc = tomllib.loads(items_raw)
    modules_doc = tomllib.loads(modules_raw)
    recipes_doc = tomllib.loads(recipes_raw)
    weapons_doc = tomllib.loads(weapons_raw)
    hulls_doc = tomllib.loads(hulls_raw) if hulls_raw else {}

    items = items_doc.get("item", [])
    modules = modules_doc.get("module", [])
    recipes = recipes_doc.get("recipe", [])
    hulls = hulls_doc.get("hull", [])

    docs: dict[str, Any] = {}
    for fname in STRUCTURED_DOC_FILES:
        p = DATA_DIR / fname
        if p.is_file():
            docs[fname] = tomllib.loads(p.read_text(encoding="utf-8"))

    return {
        "files": files,
        "items": items,
        "modules": modules,
        "recipes": recipes,
        "hulls": hulls,
        "weapons": weapons_doc,
        "docs": docs,
        "nextIds": {
            "item": next_free_id(items, items_raw, "item"),
            "module": next_free_id(modules, modules_raw, "module"),
            "recipe": next_free_id(recipes, recipes_raw, "recipe"),
            "hull": next_free_id(hulls, hulls_raw, "hull"),
        },
    }


def find_luajit() -> str | None:
    """Find luajit on PATH, or use the bundled mlua-sys luajit binary in target/."""
    import shutil

    for name in ("luajit", "luajit.exe"):
        found = shutil.which(name)
        if found:
            return found

    target_dir = REPO_ROOT / "target"
    if target_dir.is_dir():
        candidates: list[Path] = []
        for pattern in (
            "*/build/mlua-sys*/out/luajit-build/src/luajit",
            "*/build/mlua-sys*/out/luajit-build/src/luajit.exe",
            "*/build/mlua-sys/*/out/luajit-build/src/luajit",
            "*/build/mlua-sys/*/out/luajit-build/src/luajit.exe",
            "*/build/mlua-sys*/out/luajit-build/build/src/luajit",
            "*/build/mlua-sys*/out/luajit-build/build/src/luajit.exe",
            "*/build/mlua-sys/*/out/luajit-build/build/src/luajit",
            "*/build/mlua-sys/*/out/luajit-build/build/src/luajit.exe",
        ):
            for p in target_dir.glob(pattern):
                if p.is_file() and os.access(p, os.X_OK):
                    candidates.append(p)
        if candidates:
            candidates.sort(key=lambda p: p.stat().st_mtime, reverse=True)
            return str(candidates[0])

    for fallback in ("lua5.1", "lua"):
        found = shutil.which(fallback)
        if found:
            return found
    return None


def run_tool(kind: str) -> dict[str, Any]:
    luajit = find_luajit()
    if not luajit:
        return {
            "ok": False,
            "code": 127,
            "output": (
                "luajit not found on PATH or in target/*/build/mlua-sys*/out/luajit-build/build/src/.\n"
                "Build the engine once (`cargo build`) or install luajit on PATH."
            ),
        }
    cmd_map = {
        "data-check": [luajit, "tools/data-check.lua"],
        "duel-sim": [luajit, "tools/weapon-duel-sim.lua", "--trials", "8"],
        "economy": [luajit, "tools/economy-sim.lua", "--recipes"],
    }
    cmd = cmd_map.get(kind)
    if not cmd:
        return {"ok": False, "code": 1, "output": f"Unknown tool: {kind}"}
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
            timeout=60,
        )
        out = (proc.stdout or "") + (("\n" + proc.stderr) if proc.stderr else "")
        return {"ok": proc.returncode == 0, "code": proc.returncode, "output": out.strip()}
    except FileNotFoundError:
        return {"ok": False, "code": 127, "output": f"Failed to execute {luajit}"}
    except subprocess.TimeoutExpired:
        return {"ok": False, "code": 124, "output": "Command timed out after 60s"}


# ---------------------------------------------------------------------------
# HTTP server
# ---------------------------------------------------------------------------

CSRF_TOKEN_PLACEHOLDER = "__DATA_EDITOR_CSRF_TOKEN__"
CSRF_TOKEN = secrets.token_urlsafe(32)


class UnsupportedMediaTypeError(Exception):
    """Raised when a POST request does not carry Content-Type: application/json."""


class DataEditorServer(socketserver.TCPServer):
    allow_reuse_address = True

    def __init__(
        self,
        server_address: tuple[str, int],
        handler_class: type[http.server.BaseHTTPRequestHandler],
    ) -> None:
        self.csrf_token: str = secrets.token_urlsafe(32)
        super().__init__(server_address, handler_class)


class DataEditorHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: Any) -> None:
        # Quiet request logging unless verbose
        return

    def _bound_port(self) -> int:
        addr = self.server.server_address
        if not isinstance(addr, tuple):
            raise RuntimeError(f"Unexpected server address: {addr!r}")
        return int(addr[1])

    def _csrf_token(self) -> str:
        token = getattr(self.server, "csrf_token", None)
        if isinstance(token, str) and token:
            return token
        return CSRF_TOKEN

    def _guard_request(self, *, require_csrf: bool = False) -> bool:
        port = self._bound_port()
        allowed_hosts = {
            f"127.0.0.1:{port}",
            f"localhost:{port}",
            f"[::1]:{port}",
        }
        host = (self.headers.get("Host") or "").strip().lower()
        if host not in allowed_hosts:
            self._deny({"error": "Forbidden: invalid Host header"})
            return False

        allowed_origins = {
            f"http://127.0.0.1:{port}",
            f"http://localhost:{port}",
            f"http://[::1]:{port}",
        }
        origin_header = self.headers.get("Origin")
        if origin_header is not None:
            if origin_header.strip().lower() not in allowed_origins:
                self._deny({"error": "Forbidden: invalid Origin header"})
                return False

        fetch_site_header = self.headers.get("Sec-Fetch-Site")
        if fetch_site_header is not None:
            if fetch_site_header.strip().lower() not in {"same-origin", "none"}:
                self._deny({"error": "Forbidden: invalid Sec-Fetch-Site header"})
                return False

        if require_csrf:
            if origin_header is None and fetch_site_header is None:
                self._deny({"error": "Forbidden: missing Origin or Sec-Fetch-Site header"})
                return False
            provided_token = (self.headers.get("X-CSRF-Token") or "").strip()
            if not provided_token or not secrets.compare_digest(provided_token, self._csrf_token()):
                self._deny({"error": "Forbidden: invalid or missing CSRF token"})
                return False

        return True

    def _deny(self, payload: Any) -> None:
        """Refuse a request with 403 after reading what it sent (up to a cap)
        and close: a socket closed with unread data resets the connection on
        Windows, so the client would see an error, not the 403."""
        try:
            length = min(int(self.headers.get("Content-Length", "0")), 1 << 20)
        except ValueError:
            length = 0
        if length > 0:
            self.rfile.read(length)
        self.close_connection = True
        self._send_json(payload, 403)

    def _send_json(self, payload: Any, status: int = 200) -> None:
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _send_html(self, path: Path) -> None:
        html = path.read_text(encoding="utf-8").replace(
            CSRF_TOKEN_PLACEHOLDER, self._csrf_token()
        )
        body = html.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'",
        )
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def _send_js(self, path: Path) -> None:
        body = path.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "application/javascript; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self) -> dict[str, Any]:
        raw_content_type = (self.headers.get("Content-Type") or "").strip()
        if not raw_content_type or self.headers.get_content_type() != "application/json":
            raise UnsupportedMediaTypeError(
                "Unsupported Media Type: expected Content-Type application/json"
            )
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length > 0 else b"{}"
        return json.loads(raw.decode("utf-8"))

    def do_GET(self) -> None:
        if not self._guard_request(require_csrf=False):
            return
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        try:
            if path in ("/", "/index.html"):
                self._send_html(UI_DIR / "index.html")
                return
            if path == "/app.js":
                self._send_js(UI_DIR / "app.js")
                return
            if path == "/api/data":
                self._send_json(load_all_data())
                return
            if path.startswith("/api/raw/"):
                fname = os.path.basename(path[len("/api/raw/") :])
                target = DATA_DIR / fname
                if not fname.endswith(".toml") or not target.is_file():
                    self._send_json({"error": "File not found"}, 404)
                    return
                self._send_json({"file": fname, "content": target.read_text(encoding="utf-8")})
                return
            self._send_json({"error": "Not found"}, 404)
        except Exception as exc:
            self._send_json({"error": str(exc)}, 500)

    def do_POST(self) -> None:
        if not self._guard_request(require_csrf=True):
            return
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        try:
            body = self._read_json()

            if path == "/api/item":
                items_path = DATA_DIR / "items.toml"
                old_by_id = {
                    int(it["id"]): str(it["name"])
                    for it in tomllib.loads(items_path.read_text(encoding="utf-8")).get("item", [])
                }
                entry_id = int(body["id"])
                old_name = old_by_id.get(entry_id)
                new_name = str(body["name"]).strip()
                block = format_item_block(body)
                surgical_upsert_array_table(items_path, "item", "item", entry_id, block)
                cascades: list[dict[str, Any]] = []
                if old_name and old_name != new_name:
                    touched = cascade_item_rename(old_name, new_name)
                    if touched:
                        cascades.append({"from": old_name, "to": new_name, "files": touched})
                self._send_json({"ok": True, "cascades": cascades, "data": load_all_data()})
                return

            if path == "/api/module":
                entry_id = int(body["id"])
                # Optionally auto-create a matching Equipment item if requested
                if body.pop("_createItem", False):
                    items_path = DATA_DIR / "items.toml"
                    items_raw = items_path.read_text(encoding="utf-8")
                    items_arr = tomllib.loads(items_raw).get("item", [])
                    existing = {it.get("name") for it in items_arr}
                    if body["item"] not in existing:
                        new_item_id = next_free_id(items_arr, items_raw, "item")
                        item_block = format_item_block({
                            "id": new_item_id,
                            "name": body["item"],
                            "group": "Equipment",
                            "mass": body.pop("_itemMass", 15),
                            "price": body.pop("_itemPrice", 5000),
                        })
                        surgical_upsert_array_table(items_path, "item", "item", new_item_id, item_block)
                body.pop("_itemMass", None)
                body.pop("_itemPrice", None)
                block = format_module_block(body)
                surgical_upsert_array_table(DATA_DIR / "modules.toml", "module", "module", entry_id, block)
                self._send_json({"ok": True, "data": load_all_data()})
                return

            if path == "/api/recipe":
                entry_id = int(body["id"])
                block = format_recipe_block(body)
                surgical_upsert_array_table(DATA_DIR / "recipes.toml", "recipe", "recipe", entry_id, block)
                self._send_json({"ok": True, "data": load_all_data()})
                return

            if path == "/api/weapon-class":
                key = str(body["key"])
                fields = body["fields"]
                surgical_update_weapon_class(DATA_DIR / "weapons.toml", key, fields)
                self._send_json({"ok": True, "data": load_all_data()})
                return

            if path.startswith("/api/raw/"):
                fname = os.path.basename(path[len("/api/raw/") :])
                target = DATA_DIR / fname
                if not fname.endswith(".toml") or not target.is_file():
                    self._send_json({"error": "File not found"}, 404)
                    return
                content = str(body.get("content", ""))
                # Validate TOML syntax before touching disk
                tomllib.loads(content)
                target.write_text(content, encoding="utf-8")
                self._send_json({"ok": True, "data": load_all_data()})
                return

            if path == "/api/save-all":
                saved = 0
                cascades = []
                renames: dict[str, str] = {}
                items_path = DATA_DIR / "items.toml"
                old_by_id = {
                    int(it["id"]): str(it["name"])
                    for it in tomllib.loads(items_path.read_text(encoding="utf-8")).get("item", [])
                }
                for item_obj in body.get("items") or []:
                    entry_id = int(item_obj["id"])
                    old_name = old_by_id.get(entry_id)
                    new_name = str(item_obj["name"]).strip()
                    block = format_item_block(item_obj)
                    surgical_upsert_array_table(items_path, "item", "item", entry_id, block)
                    saved += 1
                    if old_name and old_name != new_name:
                        renames[old_name] = new_name
                        touched = cascade_item_rename(old_name, new_name)
                        if touched:
                            cascades.append({"from": old_name, "to": new_name, "files": touched})
                for mod_obj in body.get("modules") or []:
                    mod_copy = dict(mod_obj)
                    if mod_copy.get("item") in renames:
                        mod_copy["item"] = renames[mod_copy["item"]]
                    if mod_copy.get("name") in renames:
                        mod_copy["name"] = renames[mod_copy["name"]]
                    entry_id = int(mod_copy["id"])
                    if mod_copy.pop("_createItem", False):
                        items_raw = items_path.read_text(encoding="utf-8")
                        items_arr = tomllib.loads(items_raw).get("item", [])
                        existing = {it.get("name") for it in items_arr}
                        if mod_copy["item"] not in existing:
                            new_item_id = next_free_id(items_arr, items_raw, "item")
                            item_block = format_item_block({
                                "id": new_item_id,
                                "name": mod_copy["item"],
                                "group": "Weapon" if mod_copy.get("slot") == "weapon" else "Module",
                                "mass": mod_copy.pop("_itemMass", 15),
                                "price": mod_copy.pop("_itemPrice", 5000),
                            })
                            surgical_upsert_array_table(items_path, "item", "item", new_item_id, item_block)
                    mod_copy.pop("_itemMass", None)
                    mod_copy.pop("_itemPrice", None)
                    block = format_module_block(mod_copy)
                    surgical_upsert_array_table(DATA_DIR / "modules.toml", "module", "module", entry_id, block)
                    saved += 1
                for rec_obj in body.get("recipes") or []:
                    rec_copy = dict(rec_obj)
                    if rec_copy.get("name") in renames:
                        rec_copy["name"] = renames[rec_copy["name"]]
                    for io_key in ("inputs", "outputs"):
                        if rec_copy.get(io_key):
                            rec_copy[io_key] = [
                                {**x, "item": renames.get(x["item"], x["item"])}
                                for x in rec_copy[io_key]
                            ]
                    entry_id = int(rec_copy["id"])
                    block = format_recipe_block(rec_copy)
                    surgical_upsert_array_table(DATA_DIR / "recipes.toml", "recipe", "recipe", entry_id, block)
                    saved += 1
                for wep_obj in body.get("weapons") or []:
                    surgical_update_weapon_class(DATA_DIR / "weapons.toml", str(wep_obj["key"]), wep_obj["fields"])
                    saved += 1
                for hull_obj in body.get("hulls") or []:
                    hull_copy = dict(hull_obj)
                    if hull_copy.get("item") in renames:
                        hull_copy["item"] = renames[hull_copy["item"]]
                    entry_id = int(hull_copy["id"])
                    block = format_hull_block(hull_copy)
                    surgical_upsert_array_table(DATA_DIR / "hulls.toml", "hull", "hull", entry_id, block)
                    saved += 1
                for fname, doc_obj in (body.get("docs") or {}).items():
                    safe_name = os.path.basename(str(fname))
                    if safe_name not in STRUCTURED_DOC_FILES:
                        raise ValueError(f"Unsupported structured file: {safe_name}")
                    target = DATA_DIR / safe_name
                    existing_text = target.read_text(encoding="utf-8") if target.is_file() else ""
                    text = serialize_toml_doc(doc_obj, existing_text)
                    target.write_text(text, encoding="utf-8")
                    saved += 1
                for fname, content in (body.get("raw") or {}).items():
                    safe_name = os.path.basename(str(fname))
                    target = DATA_DIR / safe_name
                    if not safe_name.endswith(".toml") or not target.is_file():
                        raise ValueError(f"Invalid file: {safe_name}")
                    tomllib.loads(str(content))
                    target.write_text(str(content), encoding="utf-8")
                    saved += 1
                self._send_json({"ok": True, "saved": saved, "cascades": cascades, "data": load_all_data()})
                return

            if path == "/api/validate":
                kind = str(body.get("kind", "data-check"))
                self._send_json(run_tool(kind))
                return

            self._send_json({"error": "Unknown endpoint"}, 404)
        except UnsupportedMediaTypeError as exc:
            self._send_json({"error": str(exc)}, 415)
        except tomllib.TOMLDecodeError as exc:
            self._send_json({"error": f"TOML syntax error: {exc}"}, 400)
        except Exception as exc:
            self._send_json({"error": str(exc)}, 400)


def main() -> None:
    parser = argparse.ArgumentParser(description="Meridian local TOML data editor")
    parser.add_argument("--port", type=int, default=8787, help="Port to bind (default: 8787)")
    parser.add_argument("--no-open", action="store_true", help="Do not auto-open browser")
    args = parser.parse_args()

    url = f"http://127.0.0.1:{args.port}"
    with DataEditorServer(("127.0.0.1", args.port), DataEditorHandler) as httpd:
        print(f"Meridian TOML Data Editor running at {url}  (Ctrl+C to stop)")
        if not args.no_open:
            try:
                webbrowser.open(url)
            except Exception:
                pass
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\nStopped.")


if __name__ == "__main__":
    main()
