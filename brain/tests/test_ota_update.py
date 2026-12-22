#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import hashlib
import os
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path

OTA_SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "victoria_update.sh"


def _make_ota_bundle(
    work: Path, version: str, daemon_bytes: bytes, brain_marker: str
) -> tuple[Path, Path]:
    stage = work / f"stage-{version}"
    (stage / "bin").mkdir(parents=True)
    (stage / "brain" / "victoria_brain").mkdir(parents=True)
    (stage / "gui" / "build" / "flutter_assets").mkdir(parents=True)
    (stage / "scripts").mkdir(parents=True)
    (stage / "systemd").mkdir(parents=True)

    (stage / "manifest.json").write_text(f'{{"version": "{version}"}}\n')
    (stage / "bin" / "victoria-daemon").write_bytes(daemon_bytes)
    (stage / "brain" / "victoria_brain" / "__init__.py").write_text(
        f'VERSION = "{brain_marker}"\n'
    )
    (stage / "gui" / "build" / "flutter_assets" / "AssetManifest.json").write_text(
        f'{{"v": "{version}"}}\n'
    )
    (stage / "scripts" / "audio_setup.sh").write_text("#!/usr/bin/env bash\n")
    (stage / "systemd" / "victoria-daemon.service").write_text(
        f"[Unit]\nDescription=Daemon {version}\n"
    )

    bundle = work / f"victoria-ota-{version}.tar.xz"
    with tarfile.open(bundle, "w:xz") as tf:
        for item in stage.iterdir():
            tf.add(item, arcname=item.name)

    digest = hashlib.sha256(bundle.read_bytes()).hexdigest()
    sha_file = work / f"victoria-ota-{version}.tar.xz.sha256"
    sha_file.write_text(f"{digest}  {bundle.name}\n")
    return bundle, sha_file


class TestOtaUpdate(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.work = Path(self.tmp.name)
        self.root = self.work / "rootfs"
        (self.root / "usr" / "local" / "bin").mkdir(parents=True)
        (self.root / "opt" / "victoria" / "brain" / "victoria_brain").mkdir(
            parents=True
        )
        (self.root / "opt" / "victoria" / "gui" / "build" / "flutter_assets").mkdir(
            parents=True
        )
        (self.root / "opt" / "victoria" / "scripts").mkdir(parents=True)
        (self.root / "etc" / "victoria").mkdir(parents=True)
        (self.root / "etc" / "systemd" / "system").mkdir(parents=True)

        (self.root / "usr" / "local" / "bin" / "victoria-daemon").write_bytes(
            b"old-bin"
        )
        (
            self.root / "opt" / "victoria" / "brain" / "victoria_brain" / "__init__.py"
        ).write_text('VERSION = "v1"\n')
        (
            self.root / "etc" / "systemd" / "system" / "victoria-daemon.service"
        ).write_text("[Unit]\nDescription=Daemon v1\n")
        (self.root / "etc" / "victoria" / "victoria.toml").write_text("user = 'keep'\n")
        (self.root / "opt" / "victoria" / "victoria.db").write_bytes(b"sqlite-keep")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def _run_ota(self, bundle: Path, sha: Path, health_cmd: str = "true"):
        env = os.environ.copy()
        env["VICTORIA_OTA_ROOT"] = str(self.root)
        env["VICTORIA_OTA_SKIP_SYSTEMCTL"] = "1"
        env["VICTORIA_OTA_HEALTHCHECK_CMD"] = health_cmd
        return subprocess.run(
            ["bash", str(OTA_SCRIPT), "--bundle", str(bundle), "--sha256", str(sha)],
            env=env,
            capture_output=True,
            text=True,
        )

    def test_valid_bundle_applies_and_preserves_user_data(self):
        bundle, sha = _make_ota_bundle(self.work, "v2.0.0", b"new-bin", "v2")
        res = self._run_ota(bundle, sha)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(
            (self.root / "usr" / "local" / "bin" / "victoria-daemon").read_bytes(),
            b"new-bin",
        )
        self.assertIn(
            'VERSION = "v2"',
            (
                self.root
                / "opt"
                / "victoria"
                / "brain"
                / "victoria_brain"
                / "__init__.py"
            ).read_text(),
        )
        self.assertEqual(
            (self.root / "etc" / "victoria" / "victoria.toml").read_text(),
            "user = 'keep'\n",
        )
        self.assertEqual(
            (self.root / "opt" / "victoria" / "victoria.db").read_bytes(),
            b"sqlite-keep",
        )
        self.assertTrue((self.root / "opt" / "victoria" / "current").is_symlink())

    def test_tampered_sha256_is_rejected_without_changes(self):
        bundle, sha = _make_ota_bundle(self.work, "v2.0.0", b"new-bin", "v2")
        sha.write_text("0" * 64 + "  victoria-ota.tar.xz\n")
        res = self._run_ota(bundle, sha)
        self.assertNotEqual(res.returncode, 0)
        self.assertEqual(
            (self.root / "usr" / "local" / "bin" / "victoria-daemon").read_bytes(),
            b"old-bin",
        )

    def test_failed_healthcheck_rolls_back_cleanly(self):
        bundle, sha = _make_ota_bundle(self.work, "v2.1.0", b"bad-bin", "v2.1")
        res = self._run_ota(bundle, sha, health_cmd="false")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("rolled back", res.stderr.lower())
        self.assertEqual(
            (self.root / "usr" / "local" / "bin" / "victoria-daemon").read_bytes(),
            b"old-bin",
        )
        self.assertEqual(
            (
                self.root
                / "opt"
                / "victoria"
                / "brain"
                / "victoria_brain"
                / "__init__.py"
            ).read_text(),
            'VERSION = "v1"\n',
        )
        self.assertEqual(
            (
                self.root / "etc" / "systemd" / "system" / "victoria-daemon.service"
            ).read_text(),
            "[Unit]\nDescription=Daemon v1\n",
        )

    def test_ota_python_helpers_parse_and_compare_versions(self):
        from victoria_brain.ota import (
            is_newer_version,
            parse_github_release,
            read_installed_version,
            trigger_ota_install,
        )

        self.assertTrue(is_newer_version("v1.0.0", "v1.1.0"))
        self.assertFalse(is_newer_version("v1.2.0", "v1.2.0"))
        self.assertFalse(is_newer_version("v1.2.0", "v1.1.9"))
        self.assertTrue(is_newer_version("dev", "v0.1.0"))

        manifest = self.work / "manifest.json"
        manifest.write_text('{"version": "v1.4.2"}', encoding="utf-8")
        self.assertEqual(read_installed_version(manifest), "v1.4.2")

        info = parse_github_release(
            {
                "tag_name": "v1.5.0",
                "body": "Fixes and speedups",
                "assets": [
                    {"name": "victoria-ota-arm64.tar.xz", "size": 12345678},
                    {"name": "victoria-ota-arm64.tar.xz.sha256", "size": 90},
                ],
            }
        )
        self.assertEqual(info.tag, "v1.5.0")
        self.assertTrue(info.has_ota_bundle)
        self.assertEqual(info.asset_size_bytes, 12345678)

        ok, msg = trigger_ota_install(tag="bad tag; rm -rf /")
        self.assertFalse(ok)
        self.assertIn("Invalid", msg)

    def test_usb_root_bundle_detection_and_check_for_update(self):
        from victoria_brain.ota import check_for_update, find_usb_update_bundle

        usb_root = self.work / "usb"
        usb_root.mkdir()
        # Bundle inside a subdirectory must be ignored (root directory only)
        sub = usb_root / "nested"
        sub.mkdir()
        _make_ota_bundle(sub, "v9.9.9", b"nested-bin", "v9.9.9")
        self.assertIsNone(find_usb_update_bundle(usb_root=usb_root))

        # Place bundle in USB root without checksum -> error
        bundle, sha = _make_ota_bundle(usb_root, "v2.5.0", b"usb-bin", "v2.5.0")
        sha_text = sha.read_text()
        sha.unlink()

        manifest = self.work / "installed-manifest.json"
        manifest.write_text('{"version": "v1.0.0"}', encoding="utf-8")
        res_missing = check_for_update(manifest_path=manifest, usb_root=usb_root)
        self.assertEqual(res_missing.state, "error")
        self.assertEqual(res_missing.source, "usb")
        self.assertIn("checksum", res_missing.message.lower())

        # Restore matching .sha256 -> available offline from USB
        sha.write_text(sha_text)
        res_ok = check_for_update(manifest_path=manifest, usb_root=usb_root)
        self.assertEqual(res_ok.state, "available")
        self.assertEqual(res_ok.source, "usb")
        self.assertEqual(res_ok.latest_version, "v2.5.0")
        self.assertEqual(res_ok.bundle_path, str(bundle))
        self.assertEqual(res_ok.sha256_path, str(sha))
        self.assertGreater(res_ok.asset_size_bytes, 0)

    def test_trigger_ota_install_usb_writes_env_and_rejects_traversal(self):
        from unittest.mock import MagicMock, patch

        from victoria_brain.ota import trigger_ota_install

        usb_root = self.work / "usb_install"
        usb_root.mkdir()
        bundle, sha = _make_ota_bundle(usb_root, "v2.6.0", b"usb-bin", "v2.6.0")
        env_file = self.work / "ota-target.env"

        with patch(
            "subprocess.run", return_value=MagicMock(returncode=0, stdout="", stderr="")
        ):
            ok, msg = trigger_ota_install(
                tag="v2.6.0",
                env_path=env_file,
                bundle_path=bundle,
                sha256_path=sha,
                usb_root=usb_root,
            )
        self.assertTrue(ok, msg)
        env_content = env_file.read_text(encoding="utf-8")
        self.assertIn(f"VICTORIA_OTA_BUNDLE={bundle.resolve()}", env_content)
        self.assertIn(f"VICTORIA_OTA_SHA256={sha.resolve()}", env_content)

        # Path outside USB root must be rejected
        outside_bundle, outside_sha = _make_ota_bundle(
            self.work, "v2.7.0", b"bad", "v2.7.0"
        )
        ok_bad, msg_bad = trigger_ota_install(
            tag="v2.7.0",
            env_path=env_file,
            bundle_path=outside_bundle,
            sha256_path=outside_sha,
            usb_root=usb_root,
        )
        self.assertFalse(ok_bad)
        self.assertIn("USB root", msg_bad)

    def test_script_usb_flag_installs_from_usb_root(self):
        usb_root = self.work / "usb_cli"
        usb_root.mkdir()
        _make_ota_bundle(usb_root, "v3.0.0", b"usb-cli-bin", "v3.0.0")

        env = os.environ.copy()
        env["VICTORIA_OTA_ROOT"] = str(self.root)
        env["VICTORIA_OTA_SKIP_SYSTEMCTL"] = "1"
        env["VICTORIA_OTA_HEALTHCHECK_CMD"] = "true"
        res = subprocess.run(
            ["bash", str(OTA_SCRIPT), "--usb", str(usb_root)],
            env=env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertEqual(
            (self.root / "usr" / "local" / "bin" / "victoria-daemon").read_bytes(),
            b"usb-cli-bin",
        )


if __name__ == "__main__":
    unittest.main()
