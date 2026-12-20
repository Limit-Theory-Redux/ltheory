"""Unit tests for tools/data-editor.py security guards and workflows.

Run with:
    python3 -m unittest tools/test_data_editor.py -v
    python3 tools/test_data_editor.py
"""

from __future__ import annotations

import http.client
import importlib.util
import json
import re
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

TOOLS_DIR = Path(__file__).resolve().parent
DATA_EDITOR_PATH = TOOLS_DIR / "data-editor.py"


def _load_data_editor_module():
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
        self.assertIn('name = "Refined Iron"', (self.data_dir / "items.toml").read_text(encoding="utf-8"))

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


if __name__ == "__main__":
    unittest.main()
