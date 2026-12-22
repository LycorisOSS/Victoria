#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import tempfile
import unittest
from pathlib import Path

from victoria_brain.config import AppConfig, NasConfig
from victoria_brain.nas import NasManager, validate_share_name


class TestNas(unittest.TestCase):
    def test_defaults_disabled(self):
        cfg = AppConfig()
        self.assertFalse(cfg.nas.enabled)
        self.assertEqual(cfg.nas.share_name, "victoria")
        self.assertEqual(cfg.nas.mount_path, "/srv/victoria/nas")

    def test_validate_share_name(self):
        self.assertEqual(validate_share_name("media_1"), "media_1")
        with self.assertRaises(ValueError):
            validate_share_name("bad/share")
        with self.assertRaises(ValueError):
            validate_share_name("")

    def test_apply_update_roundtrip_and_samba_conf(self):
        cfg = AppConfig()
        cfg.apply_update(
            {
                "nas_enabled": True,
                "nas_share_name": "family",
                "nas_read_only": True,
                "nas_guest_ok": False,
                "nas_username": "victoria",
                "nas_password": "secret",
            }
        )
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            toml_path = base / "victoria.toml"
            cfg.save(toml_path)
            reloaded = AppConfig.from_file(toml_path)
            self.assertTrue(reloaded.nas.enabled)
            self.assertEqual(reloaded.nas.share_name, "family")
            self.assertTrue(reloaded.nas.read_only)

            smb_conf = base / "victoria-shares.conf"
            mgr = NasManager(smb_include_path=smb_conf)
            nas_cfg = NasConfig(
                enabled=True,
                share_name="family",
                mount_path=str(base / "nas"),
                read_only=True,
                guest_ok=False,
                username="victoria",
            )
            mgr.apply(nas_cfg, run_systemctl=False)
            text = smb_conf.read_text(encoding="utf-8")
            self.assertIn("[family]", text)
            self.assertIn("read only = yes", text)
            self.assertIn("valid users = victoria", text)

            nas_cfg.enabled = False
            mgr.apply(nas_cfg, run_systemctl=False)
            self.assertFalse(smb_conf.exists())

    def test_validate_username_and_error_propagation(self):
        from unittest.mock import MagicMock, patch

        from victoria_brain.nas import validate_username

        with self.assertRaises(ValueError):
            validate_username("root")
        with self.assertRaises(ValueError):
            validate_username("definitely_missing_user_99999", check_exists=True)

        fake_proc = MagicMock(returncode=1, stderr="permission denied", stdout="")
        with patch("subprocess.run", return_value=fake_proc):
            with self.assertRaises(RuntimeError):
                NasManager._set_smb_password("victoria", "secret")
            with self.assertRaises(RuntimeError):
                NasManager._systemctl("restart", "smbd.service")
