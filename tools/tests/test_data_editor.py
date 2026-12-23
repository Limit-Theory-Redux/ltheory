"""Regression and security tests for tools/data-editor.py and tools/data-editor/{index.html,app.js}.

Run with:
    python3 -m unittest tools/tests/test_data_editor.py -v
    python3 -m pytest tools/tests/test_data_editor.py
    python3 tools/tests/test_data_editor.py
"""

from __future__ import annotations

import html.parser
import http.client
import importlib.util
import json
import re
import subprocess
import tempfile
import threading
import unittest
import urllib.request
from pathlib import Path
from typing import Any
from unittest import mock

TOOLS_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = TOOLS_DIR.parent
DATA_EDITOR_PATH = TOOLS_DIR / "data-editor.py"
UI_DIR = TOOLS_DIR / "data-editor"
INDEX_HTML = UI_DIR / "index.html"
APP_JS = UI_DIR / "app.js"


def _load_data_editor_module() -> Any:
    spec = importlib.util.spec_from_file_location("data_editor", DATA_EDITOR_PATH)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


data_editor = _load_data_editor_module()

MINIMAL_ITEMS_TOML = """\
[[item]]
id = 1
name = "Iron Ore"
group = "Resource"
mass = 1.0
price = 10

# The next free item id: 2
"""

MINIMAL_MODULES_TOML = """\
# The next free module id: 1
"""

MINIMAL_RECIPES_TOML = """\
# The next free recipe id: 1
"""

MINIMAL_WEAPONS_TOML = """\
[classes.pulse]
label = "Pulse"
"""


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
        assert tag not in {"script", "img", "svg", "iframe"}, (
            f"Unexpected injected tag <{tag}> in {markup}"
        )
        for attr_name in attrs:
            assert not attr_name.startswith("on"), (
                f"Unexpected inline event handler {attr_name!r} on <{tag}>"
            )
    return parser


def _run_node_harness(script: str) -> dict[str, Any]:
    proc = subprocess.run(
        ["node", "-e", script],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
        encoding="utf-8",  # Node writes UTF-8; Windows would read its code page
    )
    if proc.returncode != 0:
        raise AssertionError(f"Node harness failed (exit {proc.returncode}):\n{proc.stderr}")
    return json.loads(proc.stdout)


class DataEditorSecurityTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmpdir = tempfile.TemporaryDirectory()
        self.data_dir = Path(self.tmpdir.name)
        (self.data_dir / "items.toml").write_text(MINIMAL_ITEMS_TOML, encoding="utf-8")
        (self.data_dir / "modules.toml").write_text(MINIMAL_MODULES_TOML, encoding="utf-8")
        (self.data_dir / "recipes.toml").write_text(MINIMAL_RECIPES_TOML, encoding="utf-8")
        (self.data_dir / "weapons.toml").write_text(MINIMAL_WEAPONS_TOML, encoding="utf-8")

        self.data_dir_patch = mock.patch.object(data_editor, "DATA_DIR", self.data_dir)
        self.data_dir_patch.start()

        self.server = data_editor.DataEditorServer(
            ("127.0.0.1", 0), data_editor.DataEditorHandler
        )
        self.port = self.server.server_address[1]
        self.token = self.server.csrf_token
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)
        self.data_dir_patch.stop()
        self.tmpdir.cleanup()

    def _request(
        self,
        method: str,
        path: str,
        *,
        headers: dict[str, str] | None = None,
        body: bytes | str | None = None,
    ) -> tuple[int, http.client.HTTPMessage, bytes]:
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            send_headers = dict(headers or {})
            conn.putrequest(method, path, skip_host="Host" in send_headers)
            body_bytes: bytes | None
            if isinstance(body, str):
                body_bytes = body.encode("utf-8")
            else:
                body_bytes = body
            if body_bytes is not None and "Content-Length" not in send_headers:
                send_headers["Content-Length"] = str(len(body_bytes))
            for k, v in send_headers.items():
                conn.putheader(k, v)
            conn.endheaders(body_bytes)
            resp = conn.getresponse()
            return resp.status, resp.headers, resp.read()
        finally:
            conn.close()

    def _valid_post_headers(self, **overrides: str | None) -> dict[str, str]:
        headers: dict[str, str] = {
            "Host": f"127.0.0.1:{self.port}",
            "Origin": f"http://127.0.0.1:{self.port}",
            "Sec-Fetch-Site": "same-origin",
            "Content-Type": "application/json",
            "X-CSRF-Token": self.token,
        }
        for key, value in overrides.items():
            if value is None:
                headers.pop(key, None)
            else:
                headers[key] = value
        return headers

    def test_distinct_per_server_csrf_tokens(self) -> None:
        other = data_editor.DataEditorServer(("127.0.0.1", 0), data_editor.DataEditorHandler)
        try:
            self.assertTrue(len(self.token) >= 32)
            self.assertTrue(len(other.csrf_token) >= 32)
            self.assertNotEqual(self.token, other.csrf_token)
        finally:
            other.server_close()

    def test_get_index_injects_csrf_token_and_headers(self) -> None:
        for host in (
            f"127.0.0.1:{self.port}",
            f"localhost:{self.port}",
            f"[::1]:{self.port}",
        ):
            with self.subTest(host=host):
                status, headers, body = self._request("GET", "/", headers={"Host": host})
                self.assertEqual(status, 200)
                self.assertEqual(headers.get("Cache-Control"), "no-store")
                self.assertIsNone(headers.get("Access-Control-Allow-Origin"))
                html = body.decode("utf-8")
                self.assertNotIn(data_editor.CSRF_TOKEN_PLACEHOLDER, html)
                match = re.search(
                    r'<meta name="csrf-token" content="([^"]+)">', html
                )
                self.assertIsNotNone(match)
                assert match is not None
                self.assertEqual(match.group(1), self.token)

    def test_invalid_host_rejected_on_get_and_post(self) -> None:
        bad_hosts = [
            f"evil.example:{self.port}",
            "evil.example",
            f"127.0.0.1:{self.port + 1}",
            "127.0.0.1",
            "localhost",
            f"127.0.0.1.evil.example:{self.port}",
        ]
        items_before = (self.data_dir / "items.toml").read_text(encoding="utf-8")

        with mock.patch.object(data_editor, "load_all_data") as mock_load, mock.patch.object(
            data_editor, "run_tool"
        ) as mock_run:
            for bad_host in bad_hosts:
                with self.subTest(method="GET", host=bad_host):
                    status, headers, _ = self._request(
                        "GET", "/api/data", headers={"Host": bad_host}
                    )
                    self.assertEqual(status, 403)
                    self.assertEqual(headers.get("Cache-Control"), "no-store")
                    self.assertIsNone(headers.get("Access-Control-Allow-Origin"))

                with self.subTest(method="POST", host=bad_host):
                    status, _, _ = self._request(
                        "POST",
                        "/api/validate",
                        headers=self._valid_post_headers(Host=bad_host),
                        body=json.dumps({"kind": "data-check"}),
                    )
                    self.assertEqual(status, 403)

            mock_load.assert_not_called()
            mock_run.assert_not_called()
        self.assertEqual(
            (self.data_dir / "items.toml").read_text(encoding="utf-8"), items_before
        )

    def test_foreign_origin_rejected_on_get_and_post(self) -> None:
        bad_origins = [
            "https://evil.example",
            "http://evil.example",
            f"https://127.0.0.1:{self.port}",
            f"http://localhost:{self.port + 1}",
            "null",
            "",
        ]
        items_before = (self.data_dir / "items.toml").read_text(encoding="utf-8")

        with mock.patch.object(data_editor, "run_tool") as mock_run:
            for bad_origin in bad_origins:
                with self.subTest(method="GET", origin=bad_origin):
                    status, _, _ = self._request(
                        "GET",
                        "/api/data",
                        headers={
                            "Host": f"127.0.0.1:{self.port}",
                            "Origin": bad_origin,
                        },
                    )
                    self.assertEqual(status, 403)

                with self.subTest(method="POST", origin=bad_origin):
                    status, _, _ = self._request(
                        "POST",
                        "/api/save-all",
                        headers=self._valid_post_headers(Origin=bad_origin),
                        body=json.dumps(
                            {
                                "items": [
                                    {
                                        "id": 1,
                                        "name": "Hacked Ore",
                                        "group": "Resource",
                                        "mass": 1.0,
                                        "price": 10,
                                    }
                                ]
                            }
                        ),
                    )
                    self.assertEqual(status, 403)

            mock_run.assert_not_called()
        self.assertEqual(
            (self.data_dir / "items.toml").read_text(encoding="utf-8"), items_before
        )

    def test_invalid_sec_fetch_site_rejected(self) -> None:
        with mock.patch.object(data_editor, "run_tool") as mock_run:
            for bad_site in ("cross-site", "same-site", "invalid"):
                with self.subTest(method="GET", site=bad_site):
                    status, _, _ = self._request(
                        "GET",
                        "/api/data",
                        headers={
                            "Host": f"127.0.0.1:{self.port}",
                            "Sec-Fetch-Site": bad_site,
                        },
                    )
                    self.assertEqual(status, 403)

                with self.subTest(method="POST", site=bad_site):
                    status, _, _ = self._request(
                        "POST",
                        "/api/validate",
                        headers=self._valid_post_headers(**{"Sec-Fetch-Site": bad_site}),
                        body=json.dumps({"kind": "data-check"}),
                    )
                    self.assertEqual(status, 403)
            mock_run.assert_not_called()

    def test_post_missing_origin_and_sec_fetch_site_rejected(self) -> None:
        with mock.patch.object(data_editor, "run_tool") as mock_run:
            status, _, _ = self._request(
                "POST",
                "/api/validate",
                headers=self._valid_post_headers(Origin=None, **{"Sec-Fetch-Site": None}),
                body=json.dumps({"kind": "data-check"}),
            )
            self.assertEqual(status, 403)
            mock_run.assert_not_called()

    def test_post_missing_or_wrong_csrf_token_rejected(self) -> None:
        items_before = (self.data_dir / "items.toml").read_text(encoding="utf-8")
        with mock.patch.object(data_editor, "run_tool") as mock_run:
            for bad_token in (None, "", "wrong-token", self.token + "x"):
                with self.subTest(token=bad_token):
                    status, _, _ = self._request(
                        "POST",
                        "/api/validate",
                        headers=self._valid_post_headers(**{"X-CSRF-Token": bad_token}),
                        body=json.dumps({"kind": "data-check"}),
                    )
                    self.assertEqual(status, 403)

                    status, _, _ = self._request(
                        "POST",
                        "/api/save-all",
                        headers=self._valid_post_headers(**{"X-CSRF-Token": bad_token}),
                        body=json.dumps(
                            {
                                "items": [
                                    {
                                        "id": 1,
                                        "name": "Mutated",
                                        "group": "Resource",
                                        "mass": 1.0,
                                        "price": 10,
                                    }
                                ]
                            }
                        ),
                    )
                    self.assertEqual(status, 403)
            mock_run.assert_not_called()
        self.assertEqual(
            (self.data_dir / "items.toml").read_text(encoding="utf-8"), items_before
        )

    def test_post_non_json_content_type_returns_415(self) -> None:
        items_before = (self.data_dir / "items.toml").read_text(encoding="utf-8")
        with mock.patch.object(data_editor, "run_tool") as mock_run:
            for bad_ct in (
                None,
                "",
                "text/plain",
                "text/plain; charset=utf-8",
                "application/x-www-form-urlencoded",
            ):
                with self.subTest(content_type=bad_ct):
                    status, _, _ = self._request(
                        "POST",
                        "/api/validate",
                        headers=self._valid_post_headers(**{"Content-Type": bad_ct}),
                        body=json.dumps({"kind": "data-check"}),
                    )
                    self.assertEqual(status, 415)
            mock_run.assert_not_called()
        self.assertEqual(
            (self.data_dir / "items.toml").read_text(encoding="utf-8"), items_before
        )

    def test_valid_loopback_get_save_and_validate_succeed(self) -> None:
        status, headers, body = self._request(
            "GET",
            "/api/data",
            headers={
                "Host": f"127.0.0.1:{self.port}",
                "Sec-Fetch-Site": "same-origin",
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(headers.get("Cache-Control"), "no-store")
        self.assertIsNone(headers.get("Access-Control-Allow-Origin"))
        payload = json.loads(body.decode("utf-8"))
        self.assertEqual(payload["items"][0]["name"], "Iron Ore")

        status, headers, body = self._request(
            "POST",
            "/api/save-all",
            headers=self._valid_post_headers(
                **{"Content-Type": "application/json; charset=utf-8"}
            ),
            body=json.dumps(
                {
                    "items": [
                        {
                            "id": 1,
                            "name": "Refined Iron",
                            "group": "Resource",
                            "mass": 1.0,
                            "price": 25,
                        }
                    ]
                }
            ),
        )
        self.assertEqual(status, 200)
        self.assertEqual(headers.get("Cache-Control"), "no-store")
        save_res = json.loads(body.decode("utf-8"))
        self.assertTrue(save_res["ok"])
        self.assertEqual(save_res["saved"], 1)
        self.assertIn(
            'name = "Refined Iron"',
            (self.data_dir / "items.toml").read_text(encoding="utf-8"),
        )

        with mock.patch.object(
            data_editor,
            "run_tool",
            return_value={"ok": True, "code": 0, "output": "all checks passed"},
        ) as mock_run:
            status, _, body = self._request(
                "POST",
                "/api/validate",
                headers=self._valid_post_headers(),
                body=json.dumps({"kind": "data-check"}),
            )
            self.assertEqual(status, 200)
            val_res = json.loads(body.decode("utf-8"))
            self.assertTrue(val_res["ok"])
            mock_run.assert_called_once_with("data-check")


class DataEditorXssAndCspTests(unittest.TestCase):
    def test_http_server_csp_and_app_js(self) -> None:
        httpd = data_editor.DataEditorServer(
            ("127.0.0.1", 0), data_editor.DataEditorHandler
        )
        port = httpd.server_address[1]
        thread = threading.Thread(target=httpd.serve_forever, daemon=True)
        thread.start()
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/") as resp:
                self.assertEqual(resp.status, 200)
                csp = resp.headers.get("Content-Security-Policy", "")
                self.assertIn("default-src 'self'", csp)
                self.assertIn("script-src 'self'", csp)
                self.assertIn("object-src 'none'", csp)
                self.assertIn("base-uri 'none'", csp)
                script_src = re.search(r"script-src\s+([^;]+)", csp)
                self.assertIsNotNone(script_src)
                assert script_src is not None
                self.assertNotIn("'unsafe-inline'", script_src.group(1))
                body = resp.read().decode("utf-8")
                self.assertIn('<script src="/app.js" defer></script>', body)

            with urllib.request.urlopen(f"http://127.0.0.1:{port}/app.js") as resp:
                self.assertEqual(resp.status, 200)
                self.assertIn("javascript", resp.headers.get("Content-Type", ""))
                js_body = resp.read().decode("utf-8")
                self.assertIn("function esc(", js_body)
        finally:
            httpd.shutdown()
            httpd.server_close()
            thread.join(timeout=5)

    def test_no_inline_event_handlers_in_source(self) -> None:
        inline_re = re.compile(
            r"(?<![\w.-])on(?:click|input|change|error|load|focus|mouseover|keydown|keyup|submit)\s*=",
            re.IGNORECASE,
        )
        index_text = INDEX_HTML.read_text(encoding="utf-8")
        self.assertIsNone(
            inline_re.search(index_text),
            "Found inline event handler attribute in index.html",
        )

        # Parse index.html directly to verify zero on* attributes
        parser = _TagAuditParser()
        parser.feed(index_text)
        parser.close()
        for tag, attrs in parser.tags:
            for attr in attrs:
                self.assertFalse(
                    attr.startswith("on"),
                    f"Inline handler {attr!r} found on <{tag}> in index.html",
                )

        app_text = APP_JS.read_text(encoding="utf-8")
        # Ensure no template literal HTML emits on*="..."
        html_attr_re = re.compile(
            r"""\s+on(?:click|input|change|error|load|focus|mouseover|keydown|keyup|submit)\s*=\s*["']""",
            re.IGNORECASE,
        )
        self.assertIsNone(
            html_attr_re.search(app_text),
            "Found inline event handler attribute in app.js template",
        )

    def test_esc_and_xss_payloads_across_renderers(self) -> None:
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

        self.assertEqual(res["escSingle"], "a&#39;b&quot;c&lt;d&gt;e&amp;f")
        self.assertEqual(res["fmtKmNull"], "")
        self.assertEqual(res["fmtKmValid"], "15")
        self.assertEqual(
            res["fmtKmEvil"], '10" onfocus="alert(1)" <img src=x onerror=alert(1)>'
        )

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
        wep_cards = [
            attrs for tag, attrs in wep_parsed.tags if tag == "fieldset" and attrs.get("data-wkey")
        ]
        self.assertTrue(
            any(a["data-wkey"] == evil_key for a in wep_cards),
            f"Expected exact weapon key in data-wkey: {wep_cards}",
        )
        wep_revert_btns = [
            attrs
            for tag, attrs in wep_parsed.tags
            if tag == "button" and attrs.get("data-action") == "revert"
        ]
        self.assertTrue(any(a.get("data-key") == evil_key for a in wep_revert_btns))

        # Verify empty/missing numeric fields render empty instead of NaN
        self.assertNotIn("NaN", res["weaponsHtml"])
        self.assertNotIn("NaN", res["itemsHtml"])
        self.assertNotIn("NaN", res["itemFormHtml"])

        # Verify malicious string in numeric-expected field stays inside value attribute as literal text
        wep_inputs = [
            attrs
            for tag, attrs in wep_parsed.tags
            if tag == "input" and "w_trk" in (attrs.get("class") or "")
        ]
        self.assertTrue(any(a.get("value") == evil_num for a in wep_inputs))

        # Verify raw filename with single quote round-trips via data-key
        raw_parsed = _audit_html(res["rawHtml"])
        raw_revert_btns = [
            attrs
            for tag, attrs in raw_parsed.tags
            if tag == "button" and attrs.get("data-action") == "revert"
        ]
        self.assertTrue(any(a.get("data-key") == evil_file for a in raw_revert_btns))

        # Verify structured doc filename and section with single quotes round-trip via data-*
        doc_parsed = _audit_html(res["docHtml"])
        sec_btns = [
            attrs
            for tag, attrs in doc_parsed.tags
            if tag == "button" and attrs.get("data-doc-action") == "select-section"
        ]
        self.assertTrue(
            any(a.get("data-fname") == evil_file and a.get("data-section") == "sec'1" for a in sec_btns)
        )

        self.assertTrue(res["weaponReverted"])
        self.assertTrue(res["rawReverted"])


if __name__ == "__main__":
    unittest.main()
