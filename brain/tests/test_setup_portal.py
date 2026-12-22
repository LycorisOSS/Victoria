#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import socket
import unittest
import urllib.request

from victoria_brain.setup_portal import SetupPortalServer, render_portal_html


class TestSetupPortal(unittest.TestCase):
    def test_render_portal_html_includes_md3_and_badges(self):
        page = render_portal_html(
            {
                "user_name": "Alexa",
                "language": "vi-VN",
                "llm_provider": "gemini",
                "has_gemini_api_key": True,
                "has_ha_token": False,
            }
        )
        self.assertIn("Victoria Phone Setup", page)
        self.assertIn("Alexa", page)
        self.assertIn("[Configured]", page)
        self.assertIn("Not set", page)

    def test_portal_endpoints_save_and_spotify(self):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]

        saved_payloads = []

        portal = SetupPortalServer(
            port=port,
            get_snapshot=lambda: {"user_name": "Alexa", "language": "en-US"},
            on_save=lambda data: (saved_payloads.append(data) is None, "Saved!"),
        )

        try:
            url = portal.start(timeout_seconds=30)
            self.assertTrue(url.startswith("http://"))

            with urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=3) as r:
                self.assertEqual(r.status, 200)
                self.assertIn("Victoria Phone Setup", r.read().decode("utf-8"))

            save_req = urllib.request.Request(
                f"http://127.0.0.1:{port}/api/save",
                data=json.dumps({"user_name": "Alexa", "llm_provider": "local"}).encode(
                    "utf-8"
                ),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(save_req, timeout=3) as r:
                res = json.loads(r.read().decode("utf-8"))
                self.assertTrue(res["ok"])
        finally:
            portal.stop()

        self.assertEqual(
            saved_payloads, [{"user_name": "Alexa", "llm_provider": "local"}]
        )

    def test_webhost_portal_get_and_save(self):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]

        saved_payloads = []

        portal = SetupPortalServer(
            port=port,
            get_snapshot=lambda: {
                "webhost_enabled": False,
                "webhost_port": 8080,
                "webhost_sftp_enabled": True,
                "has_webhost_ssh_public_key": True,
            },
            on_save=lambda data: (saved_payloads.append(data) is None, "Saved!"),
        )

        try:
            portal.start(timeout_seconds=30)
            with urllib.request.urlopen(
                f"http://127.0.0.1:{port}/webhost", timeout=3
            ) as r:
                self.assertEqual(r.status, 200)
                body = r.read().decode("utf-8")
                self.assertIn("Web Hosting &amp; SSH", body)
                self.assertIn("[Configured]", body)

            save_req = urllib.request.Request(
                f"http://127.0.0.1:{port}/api/save",
                data=json.dumps({"webhost_enabled": True, "webhost_port": 8090}).encode(
                    "utf-8"
                ),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(save_req, timeout=3) as r:
                res = json.loads(r.read().decode("utf-8"))
                self.assertTrue(res["ok"])
        finally:
            portal.stop()

        self.assertEqual(
            saved_payloads, [{"webhost_enabled": True, "webhost_port": 8090}]
        )

    def test_string_booleans_and_validation_hardening(self):
        import http.client
        import tempfile
        from pathlib import Path
        from unittest.mock import MagicMock, patch

        from victoria_brain.client import DaemonClient
        from victoria_brain.config import AppConfig
        from victoria_brain.engine import AssistantEngine
        from victoria_brain.setup_portal import SetupPortalServer

        cfg = AppConfig()
        cfg.apply_update(
            {
                "webhost_enabled": "false",
                "webhost_sftp_enabled": "0",
                "nas_enabled": "no",
                "kodi_enabled": "off",
            }
        )
        self.assertFalse(cfg.webhost.enabled)
        self.assertFalse(cfg.webhost.sftp_enabled)
        self.assertFalse(cfg.nas.enabled)
        self.assertFalse(cfg.kodi.enabled)

        with tempfile.TemporaryDirectory() as td:
            toml_path = Path(td) / "victoria.toml"
            cfg.save(toml_path)
            before_size = toml_path.stat().st_size
            self.assertGreater(before_size, 0)
            with patch.object(cfg, "to_toml", side_effect=RuntimeError("boom")):
                with self.assertRaises(RuntimeError):
                    cfg.save(toml_path)
            self.assertEqual(toml_path.stat().st_size, before_size)

            engine = AssistantEngine(db=MagicMock())
            client = DaemonClient(engine=engine, config=cfg)
            ok, msg = client._apply_config_update({"language": 123})
            self.assertFalse(ok)
            self.assertEqual(cfg.i18n.default_language, "vi")

            ok, _ = client._apply_config_update({"webhost_port": 80})
            self.assertFalse(ok)
            self.assertEqual(cfg.webhost.port, 8080)

            ok, _ = client._apply_config_update({"user_name": None})
            self.assertTrue(ok)
            engine.db.set_setting.assert_not_called()

        portal = SetupPortalServer(
            on_save=lambda _: (True, "ok"),
            get_snapshot=dict,
            port=0,
        )
        url = portal.start(timeout_seconds=10)
        try:
            self.assertNotIn(":0/", url)
            conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
            conn.request(
                "POST", "/api/save", body="{}", headers={"Content-Length": "abc"}
            )
            resp = conn.getresponse()
            self.assertEqual(resp.status, 400)
            conn.close()

            portal._get_snapshot = lambda: {"spotify_client_id": "test-client-id"}
            conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
            conn.request(
                "GET",
                "/spotify/auth",
                headers={"Host": f"192.168.100.155:{portal.port}"},
            )
            resp = conn.getresponse()
            self.assertEqual(resp.status, 302)
            loc = resp.getheader("Location") or ""
            self.assertIn(
                f"redirect_uri=http%3A%2F%2F127.0.0.1%3A{portal.port}%2Fspotify%2Fcallback",
                loc,
            )
            conn.close()
        finally:
            portal.stop()

    def test_session_token_enforced_and_on_stop_fires(self):
        import http.client
        from unittest.mock import MagicMock

        from victoria_brain.client import DaemonClient
        from victoria_brain.config import AppConfig
        from victoria_brain.engine import AssistantEngine

        stopped = []
        saved = []
        portal = SetupPortalServer(
            port=0,
            get_snapshot=lambda: {"user_name": "Alexa"},
            on_save=lambda data: (saved.append(data) is None, "Saved!"),
            session_token="secret-tok",
            on_stop=lambda: stopped.append(True),
        )
        url = portal.start(timeout_seconds=10)
        try:
            self.assertIn("token=secret-tok", url)
            conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
            conn.request("GET", "/")
            self.assertEqual(conn.getresponse().status, 403)
            conn.close()

            conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
            conn.request(
                "POST",
                "/api/save",
                body=json.dumps({"user_name": "Bad"}),
                headers={"Content-Type": "application/json"},
            )
            self.assertEqual(conn.getresponse().status, 403)
            conn.close()

            conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
            conn.request(
                "POST",
                "/api/save",
                body=json.dumps({"user_name": "Good"}),
                headers={
                    "Content-Type": "application/json",
                    "X-Victoria-Token": "secret-tok",
                },
            )
            self.assertEqual(conn.getresponse().status, 200)
            conn.close()
            self.assertEqual(saved, [{"user_name": "Good"}])
        finally:
            portal.stop()
        self.assertEqual(stopped, [True])

        cfg = AppConfig()
        cfg.daemon.auth_token = "keep-me"
        client = DaemonClient(engine=AssistantEngine(db=MagicMock()), config=cfg)
        client._apply_config_update = MagicMock(return_value=(True, "ok"))
        client._portal_save({"auth_token": "hijack", "user_name": "Alexa"})
        client._apply_config_update.assert_called_once_with({"user_name": "Alexa"})

    def test_spotify_oauth_requires_auth_and_state(self):
        import http.client
        import urllib.parse
        from unittest.mock import patch

        saved = []
        portal = SetupPortalServer(
            port=0,
            get_snapshot=lambda: {"spotify_client_id": "cid-1"},
            on_save=lambda data: (saved.append(data) is None, "Saved!"),
            get_secret=lambda _: "sec-1",
            session_token="secret-tok",
        )
        portal.start(timeout_seconds=10)
        try:
            conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
            conn.request("GET", "/spotify/auth")
            self.assertEqual(conn.getresponse().status, 403)
            conn.close()

            conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
            conn.request("GET", "/spotify/callback?code=evil")
            self.assertEqual(conn.getresponse().status, 403)
            conn.close()
            self.assertEqual(saved, [])

            conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
            conn.request("GET", "/spotify/auth?token=secret-tok")
            resp = conn.getresponse()
            self.assertEqual(resp.status, 302)
            loc = resp.getheader("Location") or ""
            conn.close()
            qs = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)
            state = (qs.get("state") or [""])[0]
            self.assertTrue(state)

            with patch(
                "victoria_brain.setup_portal.exchange_spotify_code",
                return_value={"refresh_token": "rt-ok"},
            ):
                conn = http.client.HTTPConnection("127.0.0.1", portal.port, timeout=3)
                conn.request(
                    "GET",
                    f"/spotify/callback?code=good&state={urllib.parse.quote(state)}",
                )
                cb_resp = conn.getresponse()
                self.assertEqual(cb_resp.status, 302)
                cb_loc = cb_resp.getheader("Location") or ""
                conn.close()
                self.assertIn("/spotify?connected=1", cb_loc)
                self.assertIn("token=secret-tok", cb_loc)
            self.assertEqual(saved, [{"spotify_refresh_token": "rt-ok"}])
        finally:
            portal.stop()


if __name__ == "__main__":
    unittest.main()
