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

        portal = SetupPortalServer(
            port=port,
            get_snapshot=lambda: {"user_name": "Anh", "language": "en-US"},
            on_save=lambda data: (saved_payloads.append(data) is None, "Saved!"),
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
        finally:
            portal.stop()

        self.assertEqual(
            saved_payloads, [{"user_name": "Tuan", "llm_provider": "local"}]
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


if __name__ == "__main__":
    unittest.main()
