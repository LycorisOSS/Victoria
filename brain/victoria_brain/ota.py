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
import tarfile
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Optional

DEFAULT_OTA_REPO = "LycorisOSS/Victoria"
DEFAULT_MANIFEST_PATH = Path("/opt/victoria/current/manifest.json")
DEFAULT_USB_MOUNT = Path("/run/victoria/usb")
OTA_ENV_PATH = Path("/run/victoria/ota-target.env")
OTA_ASSET_NAME = "victoria-ota-arm64.tar.xz"
OTA_SHA_ASSET_NAME = "victoria-ota-arm64.tar.xz.sha256"

_SAFE_TAG_RE = re.compile(r"^[A-Za-z0-9._-]+$")
_SAFE_REPO_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
_SAFE_USB_BUNDLE_RE = re.compile(r"^victoria-ota-[A-Za-z0-9._-]+\.tar\.xz$")
_SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$")


@dataclass(frozen=True)
class UsbUpdateBundle:
    bundle_path: Path
    sha256_path: Optional[Path]
    version: str
    size_bytes: int
    release_notes: str = ""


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
    source: str = "github"  # "github" | "usb"
    bundle_path: str = ""
    sha256_path: str = ""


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


def _read_bundle_manifest(bundle_path: Path) -> tuple[str, str]:
    """Read (version, release_notes) from manifest.json inside a local OTA tarball."""
    try:
        with tarfile.open(bundle_path, "r:xz") as tf:
            for name in ("manifest.json", "./manifest.json"):
                try:
                    member = tf.getmember(name)
                except KeyError:
                    continue
                if not member.isfile() or member.size > 65536:
                    break
                extracted = tf.extractfile(member)
                if extracted is None:
                    break
                data = json.loads(
                    extracted.read(65536).decode("utf-8", errors="replace")
                )
                if isinstance(data, dict):
                    version = str(data.get("version") or "").strip()
                    notes = str(data.get("release_notes") or "").strip()
                    if len(notes) > 1200:
                        notes = notes[:1197].rstrip() + "..."
                    return version, notes
    except Exception:
        pass
    return "", ""


def find_usb_update_bundle(
    usb_root: Optional[Path] = None,
) -> Optional[UsbUpdateBundle]:
    """Detect a Victoria OTA bundle placed directly in the root directory of a mounted USB drive."""
    root = usb_root or Path(os.environ.get("VICTORIA_USB_MOUNT") or DEFAULT_USB_MOUNT)
    if not root.is_dir():
        return None

    candidates: list[Path] = []
    try:
        for entry in root.iterdir():
            if entry.is_symlink() or not entry.is_file():
                continue
            if _SAFE_USB_BUNDLE_RE.match(entry.name):
                candidates.append(entry)
    except OSError:
        return None

    if not candidates:
        return None

    # Prefer the canonical arm64 bundle name, otherwise pick the newest matching bundle.
    candidates.sort(
        key=lambda p: (p.name != OTA_ASSET_NAME, -p.stat().st_mtime),
    )
    bundle = candidates[0]
    sha_candidate = root / f"{bundle.name}.sha256"
    sha_path = (
        sha_candidate
        if sha_candidate.is_file() and not sha_candidate.is_symlink()
        else None
    )

    version, notes = _read_bundle_manifest(bundle)
    if not version:
        # Derive fallback label from filename (e.g. victoria-ota-v1.2.0.tar.xz -> v1.2.0)
        stem = bundle.name.removeprefix("victoria-ota-").removesuffix(".tar.xz")
        version = stem if stem and stem != "arm64" else "usb-local"

    try:
        size_bytes = max(0, bundle.stat().st_size)
    except OSError:
        size_bytes = 0

    return UsbUpdateBundle(
        bundle_path=bundle,
        sha256_path=sha_path,
        version=version,
        size_bytes=size_bytes,
        release_notes=notes,
    )


def check_for_update(
    repo: Optional[str] = None,
    manifest_path: Path = DEFAULT_MANIFEST_PATH,
    timeout: float = 10.0,
    usb_root: Optional[Path] = None,
) -> OtaCheckResult:
    """Check USB root first for a local OTA package, then fall back to GitHub Releases."""
    current = read_installed_version(manifest_path)

    usb_bundle = find_usb_update_bundle(usb_root=usb_root)
    if usb_bundle is not None:
        if usb_bundle.sha256_path is None:
            return OtaCheckResult(
                state="error",
                current_version=current,
                latest_version=usb_bundle.version,
                release_notes="",
                asset_size_bytes=usb_bundle.size_bytes,
                message=(
                    f"USB update package found ({usb_bundle.bundle_path.name}), "
                    f"but missing checksum file ({usb_bundle.bundle_path.name}.sha256)."
                ),
                source="usb",
                bundle_path=str(usb_bundle.bundle_path),
            )
        notes = (
            usb_bundle.release_notes
            or f"Local USB update package: {usb_bundle.bundle_path.name}"
        )
        return OtaCheckResult(
            state="available",
            current_version=current,
            latest_version=usb_bundle.version,
            release_notes=notes,
            asset_size_bytes=usb_bundle.size_bytes,
            message=(
                f"Victoria {usb_bundle.version} found on USB "
                f"({usb_bundle.bundle_path.name}). Ready to install."
            ),
            source="usb",
            bundle_path=str(usb_bundle.bundle_path),
            sha256_path=str(usb_bundle.sha256_path),
        )

    target_repo = (
        repo or os.environ.get("VICTORIA_OTA_REPO") or DEFAULT_OTA_REPO
    ).strip()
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
    bundle_path: Optional[Path] = None,
    sha256_path: Optional[Path] = None,
    usb_root: Optional[Path] = None,
) -> tuple[bool, str]:
    """Write target OTA parameters (local USB bundle or GitHub release) and start victoria-update.service."""
    if bundle_path is not None:
        root = (
            usb_root or Path(os.environ.get("VICTORIA_USB_MOUNT") or DEFAULT_USB_MOUNT)
        ).resolve()
        try:
            b_res = bundle_path.resolve()
        except OSError:
            return False, "Invalid USB update bundle path."
        if (
            b_res.parent != root
            or bundle_path.is_symlink()
            or not b_res.is_file()
            or not _SAFE_USB_BUNDLE_RE.match(b_res.name)
        ):
            return False, "USB update package must be a valid bundle in the USB root."
        sha_p = sha256_path or (root / f"{b_res.name}.sha256")
        try:
            s_res = sha_p.resolve()
        except OSError:
            return False, "Invalid USB checksum path."
        if s_res.parent != root or sha_p.is_symlink() or not s_res.is_file():
            return False, f"Missing checksum file ({b_res.name}.sha256) on USB."
        env_lines = f"VICTORIA_OTA_BUNDLE={b_res}\nVICTORIA_OTA_SHA256={s_res}\n"
        install_label = (tag or b_res.name).strip() or b_res.name
    else:
        target_tag = (tag or "latest").strip() or "latest"
        if not _SAFE_TAG_RE.match(target_tag):
            return False, "Invalid release tag."

        target_repo = (
            repo or os.environ.get("VICTORIA_OTA_REPO") or DEFAULT_OTA_REPO
        ).strip()
        if not _SAFE_REPO_RE.match(target_repo):
            return False, "Invalid repository name."
        env_lines = f"VICTORIA_OTA_REPO={target_repo}\nVICTORIA_OTA_TAG={target_tag}\n"
        install_label = target_tag

    try:
        env_path.parent.mkdir(parents=True, exist_ok=True)
        env_path.write_text(env_lines, encoding="utf-8")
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
                f"Installing Victoria {install_label}. Services will restart automatically.",
            )
        detail = (proc.stderr or proc.stdout or "").strip()
        if detail:
            last_err = detail
    return False, last_err
