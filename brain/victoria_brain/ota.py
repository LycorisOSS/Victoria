#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""App-layer OTA update check and systemd trigger helpers."""

from __future__ import annotations

import json
import os
import re
import subprocess
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Optional

DEFAULT_OTA_REPO = "LycorisOSS/Victoria"
DEFAULT_MANIFEST_PATH = Path("/opt/victoria/current/manifest.json")
OTA_ENV_PATH = Path("/run/victoria/ota-target.env")
OTA_ASSET_NAME = "victoria-ota-arm64.tar.xz"
OTA_SHA_ASSET_NAME = "victoria-ota-arm64.tar.xz.sha256"

_SAFE_TAG_RE = re.compile(r"^[A-Za-z0-9._-]+$")
_SAFE_REPO_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
_SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$")


@dataclass(frozen=True)
class ReleaseInfo:
    tag: str
    release_notes: str
    asset_size_bytes: int
    has_ota_bundle: bool


@dataclass(frozen=True)
class OtaCheckResult:
    state: str  # "up_to_date" | "available" | "error"
    current_version: str
    latest_version: str
    release_notes: str
    asset_size_bytes: int
    message: str


def read_installed_version(
    manifest_path: Path = DEFAULT_MANIFEST_PATH,
) -> str:
    """Read the currently installed release version from manifest.json."""
    try:
        if manifest_path.is_file():
            data = json.loads(manifest_path.read_text(encoding="utf-8"))
            version = str(data.get("version") or "").strip()
            if version:
                return version
    except Exception:
        pass
    try:
        from importlib.metadata import version as pkg_version

        return pkg_version("victoria-brain")
    except Exception:
        return "dev"


def _semver_tuple(raw: str) -> Optional[tuple[int, int, int]]:
    match = _SEMVER_RE.match((raw or "").strip())
    if not match:
        return None
    return (int(match.group(1)), int(match.group(2)), int(match.group(3)))


def is_newer_version(current: str, latest: str) -> bool:
    """Return True if latest represents a newer version than current."""
    cur = (current or "").strip()
    lat = (latest or "").strip()
    if not lat:
        return False
    if not cur or cur.lower() in ("dev", "unknown"):
        return True
    if cur.lstrip("v") == lat.lstrip("v"):
        return False
    cur_sv = _semver_tuple(cur)
    lat_sv = _semver_tuple(lat)
    if cur_sv is not None and lat_sv is not None:
        return lat_sv > cur_sv
    return cur != lat


def parse_github_release(payload: dict[str, Any]) -> ReleaseInfo:
    """Extract tag, release notes, and OTA bundle metadata from GitHub JSON."""
    tag = str(payload.get("tag_name") or "").strip()
    body = str(payload.get("body") or "").strip()
    if len(body) > 1200:
        body = body[:1197].rstrip() + "..."
    assets = payload.get("assets") or []
    bundle_size = 0
    has_bundle = False
    has_sha = False
    if isinstance(assets, list):
        for asset in assets:
            if not isinstance(asset, dict):
                continue
            name = str(asset.get("name") or "")
            if name == OTA_ASSET_NAME:
                has_bundle = True
                try:
                    bundle_size = max(0, int(asset.get("size") or 0))
                except (TypeError, ValueError):
                    bundle_size = 0
            elif name == OTA_SHA_ASSET_NAME:
                has_sha = True
    return ReleaseInfo(
        tag=tag,
        release_notes=body,
        asset_size_bytes=bundle_size,
        has_ota_bundle=has_bundle and has_sha,
    )


def check_for_update(
    repo: Optional[str] = None,
    manifest_path: Path = DEFAULT_MANIFEST_PATH,
    timeout: float = 10.0,
) -> OtaCheckResult:
    """Query GitHub Releases for the latest OTA bundle and compare versions."""
    target_repo = (
        repo or os.environ.get("VICTORIA_OTA_REPO") or DEFAULT_OTA_REPO
    ).strip()
    current = read_installed_version(manifest_path)
    if not _SAFE_REPO_RE.match(target_repo):
        return OtaCheckResult(
            state="error",
            current_version=current,
            latest_version="",
            release_notes="",
            asset_size_bytes=0,
            message="Invalid OTA repository name.",
        )
    url = f"https://api.github.com/repos/{target_repo}/releases/latest"
    req = urllib.request.Request(
        url,
        headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "Victoria-OTA/1.0",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
        data = json.loads(raw)
        if not isinstance(data, dict):
            return OtaCheckResult(
                state="error",
                current_version=current,
                latest_version="",
                release_notes="",
                asset_size_bytes=0,
                message="Unexpected response from GitHub Releases.",
            )
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return OtaCheckResult(
                state="up_to_date",
                current_version=current,
                latest_version=current,
                release_notes="",
                asset_size_bytes=0,
                message="No published releases found yet.",
            )
        return OtaCheckResult(
            state="error",
            current_version=current,
            latest_version="",
            release_notes="",
            asset_size_bytes=0,
            message=f"Update check failed (HTTP {exc.code}).",
        )
    except Exception as exc:
        return OtaCheckResult(
            state="error",
            current_version=current,
            latest_version="",
            release_notes="",
            asset_size_bytes=0,
            message=f"Could not reach update server: {exc}",
        )

    info = parse_github_release(data)
    if not info.tag:
        return OtaCheckResult(
            state="error",
            current_version=current,
            latest_version="",
            release_notes="",
            asset_size_bytes=0,
            message="Latest release is missing a version tag.",
        )
    if not info.has_ota_bundle:
        return OtaCheckResult(
            state="up_to_date",
            current_version=current,
            latest_version=info.tag,
            release_notes=info.release_notes,
            asset_size_bytes=0,
            message=f"Release {info.tag} does not include an ARM64 OTA package.",
        )
    if is_newer_version(current, info.tag):
        return OtaCheckResult(
            state="available",
            current_version=current,
            latest_version=info.tag,
            release_notes=info.release_notes,
            asset_size_bytes=info.asset_size_bytes,
            message=f"Victoria {info.tag} is ready to install.",
        )
    return OtaCheckResult(
        state="up_to_date",
        current_version=current,
        latest_version=info.tag,
        release_notes=info.release_notes,
        asset_size_bytes=info.asset_size_bytes,
        message="Your device is up to date.",
    )


def trigger_ota_install(
    tag: Optional[str] = None,
    repo: Optional[str] = None,
    env_path: Path = OTA_ENV_PATH,
) -> tuple[bool, str]:
    """Write optional target tag and start victoria-update.service."""
    target_tag = (tag or "latest").strip() or "latest"
    if not _SAFE_TAG_RE.match(target_tag):
        return False, "Invalid release tag."

    target_repo = (
        repo or os.environ.get("VICTORIA_OTA_REPO") or DEFAULT_OTA_REPO
    ).strip()
    if not _SAFE_REPO_RE.match(target_repo):
        return False, "Invalid repository name."
    try:
        env_path.parent.mkdir(parents=True, exist_ok=True)
        env_path.write_text(
            f"VICTORIA_OTA_REPO={target_repo}\nVICTORIA_OTA_TAG={target_tag}\n",
            encoding="utf-8",
        )
    except OSError:
        # /run/victoria may not be writable on dev machines; proceed anyway.
        pass

    commands = (
        ["systemctl", "start", "--no-block", "victoria-update.service"],
        ["sudo", "-n", "systemctl", "start", "--no-block", "victoria-update.service"],
    )
    last_err = "systemctl is not available on this device."
    for cmd in commands:
        try:
            proc = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
        except FileNotFoundError:
            continue
        except subprocess.TimeoutExpired:
            return False, "Timed out starting victoria-update.service."
        if proc.returncode == 0:
            return (
                True,
                f"Installing Victoria {target_tag}. Services will restart automatically.",
            )
        detail = (proc.stderr or proc.stdout or "").strip()
        if detail:
            last_err = detail
    return False, last_err
