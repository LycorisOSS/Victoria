#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""On-demand downloader for optional non-distributable binaries."""

import logging
import os
import platform
import shutil
import subprocess
import tarfile
import tempfile
import time
import urllib.request
from pathlib import Path
from typing import Callable, Optional, Tuple

logger = logging.getLogger(__name__)


def _soloist_arch() -> Optional[str]:
    machine = platform.machine().lower()
    if machine in ("aarch64", "arm64"):
        return "arm64"
    if machine in ("x86_64", "amd64"):
        return "x86_64"
    return None


def _resolve_install_dir(preferred: Optional[Path] = None) -> Path:
    if preferred is not None:
        return preferred
    system_dir = Path("/usr/local/bin")
    if system_dir.is_dir() and os.access(system_dir, os.W_OK):
        return system_dir
    local_dir = Path.home() / ".local" / "bin"
    local_dir.mkdir(parents=True, exist_ok=True)
    return local_dir


def is_binary_installed(binary_id: str) -> bool:
    name = (binary_id or "").strip().lower()
    if name == "soloist":
        return bool(
            shutil.which("soloist")
            or Path("/usr/local/bin/soloist").is_file()
            or (Path.home() / ".local" / "bin" / "soloist").is_file()
        )
    if name == "samba":
        return bool(shutil.which("smbd"))
    if name == "nginx":
        return bool(shutil.which("nginx"))
    return False


def download_binary(
    binary_id: str,
    dest_dir: Optional[Path] = None,
    url_override: Optional[str] = None,
    on_progress: Optional[Callable[[int, int], None]] = None,
) -> Tuple[bool, str]:
    """Download and install an optional binary by id. Returns (ok, message)."""
    name = (binary_id or "").strip().lower()
    if name != "soloist":
        return False, f"Unknown downloadable component: {binary_id}"

    arch = _soloist_arch()
    if not arch and not url_override:
        return False, f"Unsupported CPU architecture: {platform.machine()}"

    url = (
        url_override
        or f"https://soloist-builds.spotifycdn.com/soloist_release_{arch}.tar.gz"
    )
    system_target = Path("/usr/local/bin/soloist")

    try:
        with tempfile.TemporaryDirectory() as tmp:
            archive_path = Path(tmp) / "soloist.tar.gz"
            with urllib.request.urlopen(url, timeout=60) as resp:
                total_bytes = int(resp.headers.get("Content-Length") or 0)
                downloaded = 0
                start_ts = time.monotonic()
                last_emit_ts = start_ts
                last_pct = -1
                with open(archive_path, "wb") as out:
                    while True:
                        chunk = resp.read(65536)
                        if not chunk:
                            break
                        out.write(chunk)
                        downloaded += len(chunk)
                        if on_progress:
                            now = time.monotonic()
                            elapsed = max(now - start_ts, 0.001)
                            speed_bps = int(downloaded / elapsed)
                            pct = (
                                min(100, int(downloaded * 100 / total_bytes))
                                if total_bytes > 0
                                else 0
                            )
                            if (pct - last_pct >= 5) or (now - last_emit_ts >= 0.5):
                                last_pct = pct
                                last_emit_ts = now
                                on_progress(pct, speed_bps)
            if on_progress:
                elapsed = max(time.monotonic() - start_ts, 0.001)
                on_progress(100, int(downloaded / elapsed))

            extracted_path = Path(tmp) / "soloist"
            extracted = False
            with tarfile.open(archive_path, "r:gz") as tar:
                for member in tar.getmembers():
                    if not member.isfile():
                        continue
                    base = Path(member.name).name
                    if base != "soloist" or ".." in Path(member.name).parts:
                        continue
                    src = tar.extractfile(member)
                    if src is None:
                        continue
                    extracted_path.write_bytes(src.read())
                    os.chmod(extracted_path, 0o755)
                    extracted = True
                    break

            if not extracted:
                return False, "Soloist binary was not found in archive."

            if dest_dir is not None:
                dest_dir.mkdir(parents=True, exist_ok=True)
                target_path = dest_dir / "soloist"
                shutil.copy2(extracted_path, target_path)
            elif os.access(system_target.parent, os.W_OK):
                target_path = system_target
                shutil.copy2(extracted_path, target_path)
            else:
                res = subprocess.run(
                    [
                        "sudo",
                        "-n",
                        "install",
                        "-m",
                        "0755",
                        str(extracted_path),
                        str(system_target),
                    ],
                    capture_output=True,
                    timeout=15,
                    check=False,
                )
                if res.returncode == 0:
                    target_path = system_target
                else:
                    fallback_dir = _resolve_install_dir()
                    target_path = fallback_dir / "soloist"
                    shutil.copy2(extracted_path, target_path)
    except Exception as exc:
        logger.warning("Failed to download soloist from %s: %s", url, exc)
        return False, f"Download failed: {exc}"

    if os.path.exists("/etc/systemd/system/soloist.service"):
        for cmd in (
            ["systemctl", "try-restart", "soloist.service"],
            ["sudo", "-n", "systemctl", "try-restart", "soloist.service"],
        ):
            try:
                res = subprocess.run(
                    cmd,
                    capture_output=True,
                    timeout=10,
                    check=False,
                )
                if res.returncode == 0:
                    break
            except Exception:
                pass

    return True, f"Installed Soloist to {target_path}"
