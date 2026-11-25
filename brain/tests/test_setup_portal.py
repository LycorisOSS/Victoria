#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import socket
import unittest
import urllib.request

from daqiao_brain.setup_portal import SetupPortalServer, render_portal_html


class TestSetupPortal(unittest.TestCase):
    def test_render_portal_html_includes_md3_and_badges(self):
        page = render_portal_html(
            {
                "user_name": "Tuan Anh",
                "language": "vi-VN",
                "llm_provider": "gemini",
                "has_gemini_api_key": True,
                "has_ha_token": False,
            }
        )
        self.assertIn("Daqiao Phone Setup", page)
        self.assertIn("Tuan Anh", page)
        self.assertIn("[Configured]", page)
        self.assertIn("Not set", page)

    def test_portal_endpoints_save_and_spotify(self):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]

        saved_payloads = []
        finished_urls = []

        portal = SetupPortalServer(
            port=port,
            get_snapshot=lambda: {"user_name": "Anh", "language": "en-US"},
            on_save=lambda data: (saved_payloads.append(data) is None, "Saved!"),
            on_spotify_start=lambda cid, sec: {
                "ok": True,
                "authorize_url": f"https://accounts.spotify.com/authorize?client_id={cid}",
            },
            on_spotify_finish=lambda cb: (finished_urls.append(cb) is None, "Linked!"),
        )

        try:
            url = portal.start(timeout_seconds=30)
            self.assertTrue(url.startswith("http://"))

            with urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=3) as r:
                self.assertEqual(r.status, 200)
                self.assertIn("Daqiao Phone Setup", r.read().decode("utf-8"))

            save_req = urllib.request.Request(
                f"http://127.0.0.1:{port}/api/save",
                data=json.dumps({"user_name": "Tuan", "llm_provider": "local"}).encode(
                    "utf-8"
                ),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(save_req, timeout=3) as r:
                res = json.loads(r.read().decode("utf-8"))
                self.assertTrue(res["ok"])

            sp_start = urllib.request.Request(
                f"http://127.0.0.1:{port}/spotify/start",
                data=json.dumps({"spotify_client_id": "cid123"}).encode("utf-8"),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(sp_start, timeout=3) as r:
                res = json.loads(r.read().decode("utf-8"))
                self.assertTrue(res["ok"])
                self.assertIn("cid123", res["authorize_url"])

            sp_finish = urllib.request.Request(
                f"http://127.0.0.1:{port}/spotify/finish",
                data=json.dumps(
                    {"callback_url": "http://127.0.0.1:8888/callback?code=xyz"}
                ).encode("utf-8"),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(sp_finish, timeout=3) as r:
                res = json.loads(r.read().decode("utf-8"))
                self.assertTrue(res["ok"])
        finally:
            portal.stop()

        self.assertEqual(
            saved_payloads, [{"user_name": "Tuan", "llm_provider": "local"}]
        )
        self.assertEqual(finished_urls, ["http://127.0.0.1:8888/callback?code=xyz"])


if __name__ == "__main__":
    unittest.main()
