#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Manage Samba (SMB/CIFS) network file sharing for Victoria NAS."""

import logging
import os
import pwd
import re
import subprocess
from pathlib import Path

from .config import NasConfig

logger = logging.getLogger(__name__)

_SHARE_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$")


def validate_share_name(name: str) -> str:
    cleaned = (name or "").strip()
    if not _SHARE_NAME_RE.match(cleaned):
        raise ValueError(
            "Share name must be 1-32 alphanumeric, dash, or underscore characters"
        )
    return cleaned


def validate_username(username: str, *, check_exists: bool = False) -> str:
    cleaned = (username or "victoria").strip()
    if cleaned == "root" or not re.fullmatch(r"[a-z_][a-z0-9_-]{0,31}", cleaned):
        raise ValueError("Invalid NAS username")
    if check_exists:
        try:
            pwd.getpwnam(cleaned)
        except KeyError as exc:
            raise ValueError(
                f"NAS user '{cleaned}' does not exist on this device"
            ) from exc
    return cleaned


def render_samba_share(cfg: NasConfig) -> str:
    share_name = validate_share_name(cfg.share_name)
    mount_path = (cfg.mount_path or "/srv/victoria/nas").strip()
    username = validate_username(cfg.username or "victoria")
    if any(ch in mount_path for ch in ("\n", "\r")):
        raise ValueError("NAS mount path must be single-line")
    read_only = "yes" if cfg.read_only else "no"
    guest_ok = "yes" if cfg.guest_ok else "no"
    lines = [
        "# Managed by Victoria NasManager",
        f"[{share_name}]",
        f"    path = {mount_path}",
        "    browseable = yes",
        f"    read only = {read_only}",
        f"    guest ok = {guest_ok}",
        "    create mask = 0644",
        "    directory mask = 0755",
        f"    force user = {username}",
    ]
    if not cfg.guest_ok:
        lines.append(f"    valid users = {username}")
    lines.append("")
    return "\n".join(lines)


class NasManager:
    """Applies [nas] settings to Samba and systemd units."""

    def __init__(
        self,
        smb_include_path: Path = Path("/etc/samba/victoria-shares.conf"),
    ) -> None:
        self.smb_include_path = smb_include_path

    def apply(self, cfg: NasConfig, run_systemctl: bool = True) -> None:
        mount_path = Path(cfg.mount_path or "/srv/victoria/nas")
        if cfg.enabled:
            if run_systemctl:
                validate_username(cfg.username or "victoria", check_exists=True)
            content = render_samba_share(cfg)
            mount_path.mkdir(parents=True, exist_ok=True)
            self._write_text(self.smb_include_path, content, mode=0o644)
        else:
            self._remove_file(self.smb_include_path)

        if not run_systemctl:
            return

        if cfg.enabled:
            if cfg.password and not cfg.guest_ok:
                self._set_smb_password(cfg.username or "victoria", cfg.password)
            self._systemctl("restart", "smbd.service")
            self._systemctl("restart", "nmbd.service")
        else:
            self._systemctl("stop", "smbd.service")
            self._systemctl("stop", "nmbd.service")

    @staticmethod
    def _set_smb_password(username: str, password: str) -> None:
        try:
            proc = subprocess.run(
                ["smbpasswd", "-s", "-a", username],
                input=f"{password}\n{password}\n",
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
        except OSError as exc:
            raise RuntimeError(f"smbpasswd unavailable: {exc}") from exc
        if proc.returncode != 0:
            err = (proc.stderr or proc.stdout).strip() or f"exit {proc.returncode}"
            raise RuntimeError(f"smbpasswd failed for {username}: {err}")

    @staticmethod
    def _write_text(path: Path, content: str, mode: int) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
        try:
            os.chmod(path, mode)
        except OSError:
            pass

    @staticmethod
    def _remove_file(path: Path) -> None:
        try:
            path.unlink(missing_ok=True)
        except OSError:
            pass

    @staticmethod
    def _systemctl(action: str, unit: str) -> None:
        try:
            res = subprocess.run(
                ["systemctl", action, unit],
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
        except OSError as exc:
            raise RuntimeError(f"systemctl {action} {unit} unavailable: {exc}") from exc
        if res.returncode != 0:
            err = (res.stderr or res.stdout).strip() or f"exit {res.returncode}"
            raise RuntimeError(f"systemctl {action} {unit} failed: {err}")


def main(argv: list[str] | None = None) -> int:
    import sys

    from .config import AppConfig

    args = argv if argv is not None else sys.argv[1:]
    config_path = Path(args[0]) if args else Path("/etc/victoria/victoria.toml")
    cfg = AppConfig.load(config_path)
    NasManager().apply(cfg.nas, run_systemctl=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
