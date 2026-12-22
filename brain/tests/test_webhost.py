#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import tempfile
import unittest
from pathlib import Path

from victoria_brain.config import AppConfig, WebHostConfig
from victoria_brain.webhost import WebHostManager, validate_ssh_public_key


class TestWebHost(unittest.TestCase):
    def test_defaults_disabled(self):
        cfg = AppConfig()
        self.assertFalse(cfg.webhost.enabled)
        self.assertFalse(cfg.webhost.sftp_enabled)
        self.assertFalse(cfg.webhost.developer_ssh_enabled)
        self.assertEqual(cfg.webhost.port, 8080)
        self.assertEqual(cfg.webhost.root_dir, "/srv/victoria/www")

    def test_apply_update_and_toml_roundtrip(self):
        cfg = AppConfig()
        cfg.apply_update(
            {
                "webhost_enabled": True,
                "webhost_port": 9090,
                "webhost_sftp_enabled": True,
                "webhost_developer_ssh_enabled": False,
                "webhost_ssh_public_key": "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest user@host",
            }
        )
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "victoria.toml"
            cfg.save(path)
            reloaded = AppConfig.from_file(path)

        self.assertTrue(reloaded.webhost.enabled)
        self.assertEqual(reloaded.webhost.port, 9090)
        self.assertTrue(reloaded.webhost.sftp_enabled)
        self.assertFalse(reloaded.webhost.developer_ssh_enabled)
        self.assertIn("ssh-ed25519", reloaded.webhost.ssh_public_key)

    def test_validate_ssh_public_key(self):
        key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest user@host"
        self.assertEqual(validate_ssh_public_key(key), key)
        self.assertEqual(validate_ssh_public_key(""), "")
        with self.assertRaises(ValueError):
            validate_ssh_public_key("not-a-valid-key")
        with self.assertRaises(ValueError):
            validate_ssh_public_key(f"{key}\nssh-ed25519 AAAABBB")

    def test_manager_writes_nginx_and_sftp_dropin(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            mgr = WebHostManager(
                nginx_conf_path=base / "webhost-nginx.conf",
                sshd_dropin_path=base / "99-victoria-webhost.conf",
                webhost_keys_path=base / "victoria_webhost_keys",
                dev_keys_path=base / "dev_authorized_keys",
            )
            cfg = WebHostConfig(
                enabled=True,
                port=8085,
                root_dir=str(base / "www"),
                sftp_enabled=True,
                developer_ssh_enabled=True,
                ssh_public_key="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest user@host",
            )
            mgr.apply(cfg, run_systemctl=False)

            nginx_text = (base / "webhost-nginx.conf").read_text(encoding="utf-8")
            self.assertIn("listen 8085 default_server;", nginx_text)
            self.assertIn(f"root {base / 'www' / 'html'};", nginx_text)

            sshd_text = (base / "99-victoria-webhost.conf").read_text(encoding="utf-8")
            self.assertIn("Match User webhost", sshd_text)
            self.assertIn("ForceCommand internal-sftp", sshd_text)
            self.assertIn(f"ChrootDirectory {base / 'www'}", sshd_text)

            dev_keys = (base / "dev_authorized_keys").read_text(encoding="utf-8")
            self.assertIn("AAAAC3NzaC1lZDI1NTE5AAAAITest", dev_keys)

            # Disabling SFTP removes the sshd drop-in and webhost keys.
            cfg.sftp_enabled = False
            mgr.apply(cfg, run_systemctl=False)
            self.assertFalse((base / "99-victoria-webhost.conf").exists())
            self.assertFalse((base / "victoria_webhost_keys").exists())

    def test_systemctl_failure_raises_runtime_error(self):
        from unittest.mock import MagicMock, patch

        fake_proc = MagicMock(returncode=1, stderr="unit failed", stdout="")
        with patch("subprocess.run", return_value=fake_proc):
            with self.assertRaises(RuntimeError):
                WebHostManager._systemctl("restart", "victoria-webhost.service")
