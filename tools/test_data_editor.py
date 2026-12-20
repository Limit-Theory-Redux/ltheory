"""Regression tests for tools/data-editor.py and tools/data-editor/{index.html,app.js}.

Run with:
    python3 -m pytest tools/test_data_editor.py
    python3 tools/test_data_editor.py
"""
from __future__ import annotations

import html.parser
import importlib.util
import json
import re
import socketserver
import subprocess
import threading
import urllib.request
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
EDITOR_PY = REPO_ROOT / "tools" / "data-editor.py"
UI_DIR = REPO_ROOT / "tools" / "data-editor"
INDEX_HTML = UI_DIR / "index.html"
APP_JS = UI_DIR / "app.js"


def _load_editor_module() -> Any:
    spec = importlib.util.spec_from_file_location("data_editor_mod", EDITOR_PY)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class _TagAuditParser(html.parser.HTMLParser):
    """Collects every parsed HTML tag, attribute, and text node for XSS assertions."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.tags: list[tuple[str, dict[str, str | None]]] = []
        self.texts: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        self.tags.append((tag.lower(), {k.lower(): v for k, v in attrs}))

    def handle_data(self, data: str) -> None:
        self.texts.append(data)


def _audit_html(markup: str) -> _TagAuditParser:
    parser = _TagAuditParser()
    parser.feed(markup)
    parser.close()
    for tag, attrs in parser.tags:
        assert tag not in {"script", "img", "svg", "iframe"}, f"Unexpected injected tag <{tag}> in {markup}"
        for attr_name in attrs:
            assert not attr_name.startswith("on"), f"Unexpected inline event handler {attr_name!r} on <{tag}>"
    return parser


def _run_node_harness(script: str) -> dict[str, Any]:
    proc = subprocess.run(
        ["node", "-e", script],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        raise AssertionError(f"Node harness failed (exit {proc.returncode}):\n{proc.stderr}")
    return json.loads(proc.stdout)


def test_http_server_csp_and_app_js() -> None:
    mod = _load_editor_module()
    socketserver.TCPServer.allow_reuse_address = True
    httpd = socketserver.TCPServer(("127.0.0.1", 0), mod.DataEditorHandler)
    port = httpd.server_address[1]
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/") as resp:
            assert resp.status == 200
            csp = resp.headers.get("Content-Security-Policy", "")
            assert "default-src 'self'" in csp
            assert "script-src 'self'" in csp
            assert "object-src 'none'" in csp
            assert "base-uri 'none'" in csp
            script_src = re.search(r"script-src\s+([^;]+)", csp)
            assert script_src and "'unsafe-inline'" not in script_src.group(1)
            body = resp.read().decode("utf-8")
            assert '<script src="/app.js" defer></script>' in body

        with urllib.request.urlopen(f"http://127.0.0.1:{port}/app.js") as resp:
            assert resp.status == 200
            assert "javascript" in resp.headers.get("Content-Type", "")
            js_body = resp.read().decode("utf-8")
            assert "function esc(" in js_body
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_no_inline_event_handlers_in_source() -> None:
    inline_re = re.compile(
        r"(?<![\w.-])on(?:click|input|change|error|load|focus|mouseover|keydown|keyup|submit)\s*=",
        re.IGNORECASE,
    )
    index_text = INDEX_HTML.read_text(encoding="utf-8")
    assert not inline_re.search(index_text), "Found inline event handler attribute in index.html"

    # Parse index.html directly to verify zero on* attributes
    parser = _TagAuditParser()
    parser.feed(index_text)
    parser.close()
    for tag, attrs in parser.tags:
        for attr in attrs:
            assert not attr.startswith("on"), f"Inline handler {attr!r} found on <{tag}> in index.html"

    app_text = APP_JS.read_text(encoding="utf-8")
    # Ensure no template literal HTML emits on*="..."
    html_attr_re = re.compile(
        r"""\s+on(?:click|input|change|error|load|focus|mouseover|keydown|keyup|submit)\s*=\s*["']""",
        re.IGNORECASE,
    )
    assert not html_attr_re.search(app_text), "Found inline event handler attribute in app.js template"


def test_esc_and_xss_payloads_across_renderers() -> None:
    app_js_path = json.dumps(str(APP_JS))
    node_script = f"""
const fs = require('fs');
const vm = require('vm');

const elements = new Map();
function makeEl(id) {{
  if (!elements.has(id)) {{
    elements.set(id, {{
      id,
      innerHTML: '',
      textContent: '',
      value: '',
      style: {{}},
      className: '',
      dataset: {{}},
      classList: {{ add(){{}}, remove(){{}}, contains(){{ return false; }} }},
      addEventListener(){{}},
      querySelector(){{ return null; }},
      querySelectorAll(){{ return []; }},
      focus(){{}},
    }});
  }}
  return elements.get(id);
}}

const sandbox = {{
  console,
  Number, String, Boolean, Array, Object, Map, Set, JSON, Math, RegExp, Date, Error, parseInt, parseFloat, isNaN,
  setTimeout: () => 0,
  clearTimeout: () => {{}},
  confirm: () => true,
  fetch: async () => ({{ ok: true, json: async () => ({{ files: [], items: [], modules: [], recipes: [], hulls: [], weapons: {{}}, docs: {{}}, nextIds: {{}} }}) }}),
  localStorage: {{ getItem: () => null, setItem() {{}} }},
  CSS: {{ escape: s => String(s) }},
  window: {{ addEventListener() {{}} }},
  document: {{
    body: {{ style: {{}} }},
    getElementById: id => makeEl(id),
    querySelector: () => null,
    querySelectorAll: () => [],
    createElement: () => makeEl('tmp'),
  }},
}};
sandbox.globalThis = sandbox;
const code = fs.readFileSync({app_js_path}, 'utf8').replace(/reloadAll\\(\\);\\s*$/, '');
const ctx = vm.createContext(sandbox);
vm.runInContext(code, ctx);
const out = vm.runInContext(`(() => {{
const evilNum = '10" onfocus="alert(1)" <img src=x onerror=alert(1)>';
const evilKey = "laser');alert(1);// \\\\"quoted\\\\"";
const evilFile = "evil'file.toml";

DB = {{
  files: [evilFile],
  items: [
    {{ id: 1, name: 'Test', group: 'Ore', volume: evilNum, mass: evilNum, price: evilNum, description: 'desc' }},
    {{ id: 2, name: 'Empty', group: 'Ore', volume: null, mass: null, price: null, description: '' }},
  ],
  modules: [
    {{ id: 1, name: 'Mod', item: 'Test', slot: 'module', class: 'M', effects: {{ add: {{ hp: evilNum }}, scale: {{ dps: evilNum }} }} }},
  ],
  recipes: [
    {{ id: 1, name: 'Rec', class: 'Factory', duration: evilNum, inputs: [{{ item: 'Test', count: evilNum }}], outputs: [{{ item: 'Test', count: evilNum }}] }},
  ],
  hulls: [
    {{ id: 1, name: 'Ship', class: 'S', role: 'Scout', item: 'Test', moduleSlots: evilNum, auxiliarySlots: evilNum, stats: {{ maxHealth: evilNum, maxShield: evilNum }}, sockets: [{{ pairId: 'ForeOuter', zone: 'Fore', surfaceBand: 'Top', mountSizeClass: 'M', mountRole: 'Line', z: evilNum, xFactor: evilNum }}] }},
  ],
  weapons: {{
    classes: {{
      [evilKey]: {{
        label: "Beam 'X'",
        description: 'test',
        optimal_m: evilNum,
        falloff_m: null,
        tracking: evilNum,
        shield_mult: evilNum,
        armor_mult: evilNum,
        guided: true,
        anti_swarm: false,
      }},
      clean_empty: {{
        label: 'Clean',
        description: '',
        optimal_m: null,
        falloff_m: undefined,
        tracking: null,
        shield_mult: 1.0,
        armor_mult: 1.0,
      }},
    }},
  }},
  docs: {{
    [evilFile]: {{
      "sec'1": {{
        title: "hello 'world'",
        flag: true,
        num: 5,
      }},
    }},
  }},
  nextIds: {{ item: 3, module: 2, recipe: 2, hull: 2 }},
}};

const app = document.getElementById('app');
const res = {{}};

res.escSingle = esc("a'b\\\\"c<d>e&f");
res.fmtKmNull = fmtKm(null);
res.fmtKmValid = fmtKm(15000);
res.fmtKmEvil = fmtKm(evilNum);

STATE.selectedId = 1;
renderItems(app);
res.itemsHtml = app.innerHTML;
res.itemFormHtml = document.getElementById('itemEditor').innerHTML;
res.ttPrevHtml = document.getElementById('ttPrev').innerHTML;

renderModules(app);
res.modulesHtml = app.innerHTML;
res.modFormHtml = document.getElementById('modEditor').innerHTML;

renderRecipes(app);
res.recipesHtml = app.innerHTML;
res.recFormHtml = document.getElementById('recEditor').innerHTML;

renderHulls(app);
res.hullsHtml = app.innerHTML;
res.hullFormHtml = document.getElementById('hullEditor').innerHTML;

DRAFT.weapons[evilKey] = DB.weapons.classes[evilKey];
renderWeapons(app);
res.weaponsHtml = app.innerHTML;

STATE.rawFile = evilFile;
DRAFT.raw[evilFile] = 'a = 1';
renderRaw(app);
res.rawHtml = app.innerHTML;

DRAFT.docs[evilFile] = DB.docs[evilFile];
renderStructuredDoc(app, evilFile);
res.docHtml = app.innerHTML;

res.cellVol = formatCellHtml('items', DB.items[0], 'volume');
res.cellMass = formatCellHtml('items', DB.items[0], 'mass');
res.cellPrice = formatCellHtml('items', DB.items[0], 'price');
res.cellDur = formatCellHtml('recipes', DB.recipes[0], 'duration');
res.cellSlots = formatCellHtml('hulls', DB.hulls[0], 'moduleSlots');

revertSingle('weapons', evilKey);
res.weaponReverted = !(evilKey in DRAFT.weapons);
revertSingle('raw', evilFile);
res.rawReverted = !(evilFile in DRAFT.raw);
return res;
}})()`, ctx);

process.stdout.write(JSON.stringify(out));
"""
    res = _run_node_harness(node_script)

    assert res["escSingle"] == "a&#39;b&quot;c&lt;d&gt;e&amp;f"
    assert res["fmtKmNull"] == ""
    assert res["fmtKmValid"] == "15"
    assert res["fmtKmEvil"] == '10" onfocus="alert(1)" <img src=x onerror=alert(1)>'

    evil_num = '10" onfocus="alert(1)" <img src=x onerror=alert(1)>'
    evil_key = "laser');alert(1);// \"quoted\""
    evil_file = "evil'file.toml"

    # Audit every rendered HTML fragment for zero injected tags and zero on* attributes
    for key in (
        "itemsHtml",
        "itemFormHtml",
        "ttPrevHtml",
        "modulesHtml",
        "modFormHtml",
        "recipesHtml",
        "recFormHtml",
        "hullsHtml",
        "hullFormHtml",
        "weaponsHtml",
        "rawHtml",
        "docHtml",
        "cellVol",
        "cellMass",
        "cellPrice",
        "cellDur",
        "cellSlots",
    ):
        _audit_html(res[key])

    # Verify weapon class key with single & double quotes round-trips via data-wkey / data-key without double-escaping
    wep_parsed = _audit_html(res["weaponsHtml"])
    wep_cards = [attrs for tag, attrs in wep_parsed.tags if tag == "fieldset" and attrs.get("data-wkey")]
    assert any(a["data-wkey"] == evil_key for a in wep_cards), f"Expected exact weapon key in data-wkey: {wep_cards}"
    wep_revert_btns = [
        attrs for tag, attrs in wep_parsed.tags if tag == "button" and attrs.get("data-action") == "revert"
    ]
    assert any(a.get("data-key") == evil_key for a in wep_revert_btns)

    # Verify empty/missing numeric fields render empty instead of NaN
    assert "NaN" not in res["weaponsHtml"]
    assert "NaN" not in res["itemsHtml"]
    assert "NaN" not in res["itemFormHtml"]

    # Verify malicious string in numeric-expected field stays inside value attribute as literal text
    wep_inputs = [attrs for tag, attrs in wep_parsed.tags if tag == "input" and attrs.get("class") and "w_trk" in attrs["class"]]
    assert any(a.get("value") == evil_num for a in wep_inputs)

    # Verify raw filename with single quote round-trips via data-key
    raw_parsed = _audit_html(res["rawHtml"])
    raw_revert_btns = [
        attrs for tag, attrs in raw_parsed.tags if tag == "button" and attrs.get("data-action") == "revert"
    ]
    assert any(a.get("data-key") == evil_file for a in raw_revert_btns)

    # Verify structured doc filename and section with single quotes round-trip via data-*
    doc_parsed = _audit_html(res["docHtml"])
    sec_btns = [
        attrs for tag, attrs in doc_parsed.tags if tag == "button" and attrs.get("data-doc-action") == "select-section"
    ]
    assert any(a.get("data-fname") == evil_file and a.get("data-section") == "sec'1" for a in sec_btns)

    assert res["weaponReverted"] is True
    assert res["rawReverted"] is True


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} data editor security tests passed.")
