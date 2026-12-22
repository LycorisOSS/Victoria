#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Manage static web hosting, chrooted SFTP deploy, and optional developer SSH."""

import logging
import os
import subprocess
from pathlib import Path
from typing import Optional

from .config import WebHostConfig

logger = logging.getLogger(__name__)

_VALID_KEY_PREFIXES = (
    "ssh-ed25519 ",
    "ssh-rsa ",
    "ecdsa-sha2-nistp256 ",
    "ecdsa-sha2-nistp384 ",
    "ecdsa-sha2-nistp521 ",
    "sk-ssh-ed25519@openssh.com ",
    "sk-ecdsa-sha2-nistp256@openssh.com ",
)


def validate_ssh_public_key(key: str) -> str:
    cleaned = (key or "").strip()
    if not cleaned:
        return ""
    if "\n" in cleaned or "\r" in cleaned:
        raise ValueError("SSH public key must be a single line")
    if not cleaned.startswith(_VALID_KEY_PREFIXES):
        raise ValueError("Unsupported SSH public key format")
    return cleaned


def render_nginx_config(port: int, site_dir: Path) -> str:
    if not (1 <= int(port) <= 65535):
        raise ValueError(f"Invalid HTTP port: {port}")
    site_str = str(site_dir)
    if any(ch in site_str for ch in ("\n", "\r", ";", "{", "}")):
        raise ValueError("Invalid characters in webhost site directory")
    return "\n".join(
        [
            "worker_processes 1;",
            "pid /run/victoria-webhost/nginx.pid;",
            "error_log stderr warn;",
            "events { worker_connections 64; }",
            "http {",
            "    include /etc/nginx/mime.types;",
            "    default_type application/octet-stream;",
            "    client_body_temp_path /run/victoria-webhost/client_body;",
            "    proxy_temp_path /run/victoria-webhost/proxy;",
            "    fastcgi_temp_path /run/victoria-webhost/fastcgi;",
            "    uwsgi_temp_path /run/victoria-webhost/uwsgi;",
            "    scgi_temp_path /run/victoria-webhost/scgi;",
            "    sendfile on;",
            "    access_log off;",
            "    server {",
            f"        listen {port} default_server;",
            "        server_name _;",
            f"        root {site_dir};",
            "        index index.html index.htm;",
            "        autoindex off;",
            "        location / {",
            "            try_files $uri $uri/ =404;",
            "        }",
            "    }",
            "}",
            "",
        ]
    )


def render_sshd_sftp_config(root_dir: Path, key_file: Path) -> str:
    return "\n".join(
        [
            "# Managed by Victoria WebHostManager",
            "Match User webhost",
            f"    ChrootDirectory {root_dir}",
            "    ForceCommand internal-sftp",
            f"    AuthorizedKeysFile {key_file}",
            "    PasswordAuthentication no",
            "    AllowTcpForwarding no",
            "    X11Forwarding no",
            "",
        ]
    )


class WebHostManager:
    """Applies [webhost] settings to nginx, sshd, and systemd units."""

    def __init__(
        self,
        nginx_conf_path: Path = Path("/etc/victoria/webhost-nginx.conf"),
        sshd_dropin_path: Path = Path(
            "/etc/ssh/sshd_config.d/99-victoria-webhost.conf"
        ),
        webhost_keys_path: Path = Path("/etc/ssh/victoria_webhost_keys"),
        dev_keys_path: Optional[Path] = None,
    ) -> None:
        self.nginx_conf_path = nginx_conf_path
        self.sshd_dropin_path = sshd_dropin_path
        self.webhost_keys_path = webhost_keys_path
        self.dev_keys_path = dev_keys_path or (Path.home() / ".ssh" / "authorized_keys")

    def apply(
        self,
        cfg: WebHostConfig,
        run_systemctl: bool = True,
        stop_ssh_if_disabled: bool = False,
    ) -> None:
        root_dir = Path(cfg.root_dir or "/srv/victoria/www")
        site_dir = root_dir / "html"
        key = validate_ssh_public_key(cfg.ssh_public_key)

        if cfg.enabled:
            self._write_text(
                self.nginx_conf_path,
                render_nginx_config(cfg.port, site_dir),
                mode=0o644,
            )
        else:
            self._remove_file(self.nginx_conf_path)

        if cfg.sftp_enabled and key:
            self._write_text(self.webhost_keys_path, key + "\n", mode=0o644)
            self._write_text(
                self.sshd_dropin_path,
                render_sshd_sftp_config(root_dir, self.webhost_keys_path),
                mode=0o644,
            )
        else:
            self._remove_file(self.sshd_dropin_path)
            if not cfg.sftp_enabled:
                self._remove_file(self.webhost_keys_path)

        if cfg.developer_ssh_enabled and key:
            self._ensure_key_present(self.dev_keys_path, key)
        elif key:
            self._remove_key(self.dev_keys_path, key)

        if not run_systemctl:
            return

        if cfg.enabled:
            self._systemctl("restart", "victoria-webhost.service")
        else:
            self._systemctl("stop", "victoria-webhost.service")

        if cfg.sftp_enabled or cfg.developer_ssh_enabled:
            self._systemctl("reload-or-restart", "ssh.service")
        elif stop_ssh_if_disabled:
            self._systemctl("stop", "ssh.service")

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
        except PermissionError:
            try:
                path.write_text("", encoding="utf-8")
            except OSError:
                pass
        except OSError:
            pass

    @staticmethod
    def _ensure_key_present(path: Path, key: str) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        try:
            os.chmod(path.parent, 0o700)
        except OSError:
            pass
        existing = path.read_text(encoding="utf-8") if path.is_file() else ""
        lines = [line.strip() for line in existing.splitlines() if line.strip()]
        if key not in lines:
            lines.append(key)
            path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        try:
            os.chmod(path, 0o600)
        except OSError:
            pass

    @staticmethod
    def _remove_key(path: Path, key: str) -> None:
        if not path.is_file():
            return
        try:
            existing = path.read_text(encoding="utf-8")
            lines = [line.strip() for line in existing.splitlines() if line.strip()]
            filtered = [line for line in lines if line != key]
            if len(filtered) != len(lines):
                path.write_text(
                    ("\n".join(filtered) + "\n") if filtered else "",
                    encoding="utf-8",
                )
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
