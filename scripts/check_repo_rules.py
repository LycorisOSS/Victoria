#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
"""Repository guardrails for Daqiao."""

from __future__ import annotations

import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent

FORBIDDEN_SPOTIFY_PATTERNS = [
    (
        re.compile(r"\blibrespot\b"),
        "Use Spotify Soloist (`soloist` / `SoloistClient`) instead of `librespot`.",
    ),
    (
        re.compile(r"\bgo-librespot\b"),
        "Use Spotify Soloist (`soloist` / `SoloistClient`) instead of `go-librespot`.",
    ),
    (
        re.compile(r"\bSpotifyWebClient\b"),
        "Use `SoloistClient` in `brain/daqiao_brain/spotify/client.py` instead of `SpotifyWebClient`.",
    ),
    (
        re.compile(r"\bspotify_client_id\b"),
        "Use `spotify_soloist_api_key` (`SpotifyConfig.soloist_api_key`) instead of `spotify_client_id`.",
    ),
    (
        re.compile(r"\bspotify_client_secret\b"),
        "Use `spotify_soloist_api_key` (`SpotifyConfig.soloist_api_key`) instead of `spotify_client_secret`.",
    ),
    (
        re.compile(r"\bspotify_refresh_token\b"),
        "Use `spotify_soloist_api_key` (`SpotifyConfig.soloist_api_key`) instead of `spotify_refresh_token`.",
    ),
    (
        re.compile(r"\bSPOTIFY_(CLIENT_ID|CLIENT_SECRET|REFRESH_TOKEN)\b"),
        "Use `SPOTIFY_SOLOIST_API_KEY` instead of legacy Spotify OAuth secrets.",
    ),
]

FORBIDDEN_STATUS_EMOJIS = re.compile(r"[✅❌⚠️🚀🎉🔥]")

SCAN_DIRS = (
    "brain",
    "daemon/src",
    "gui/lib",
    "gui/test",
    "scripts",
    "systemd",
    ".github/workflows",
)
SCAN_EXTS = {".py", ".rs", ".dart", ".sh", ".service", ".toml", ".md", ".yml"}


def check_forbidden_patterns() -> list[str]:
    errors: list[str] = []
    self_path = Path(__file__).resolve()
    for rel_dir in SCAN_DIRS:
        base = REPO_ROOT / rel_dir
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file() or path.suffix not in SCAN_EXTS:
                continue
            if path.resolve() == self_path:
                continue
            try:
                text = path.read_text(encoding="utf-8")
            except UnicodeDecodeError:
                continue
            rel = path.relative_to(REPO_ROOT)
            for lineno, line in enumerate(text.splitlines(), start=1):
                for pattern, hint in FORBIDDEN_SPOTIFY_PATTERNS:
                    if pattern.search(line):
                        errors.append(f"{rel}:{lineno}: {hint}")
                if FORBIDDEN_STATUS_EMOJIS.search(line):
                    errors.append(
                        f"{rel}:{lineno}: Use [PASS]/[FAIL]/[INFO]/[WARN]/[ERROR] instead of status emojis (AGENTS.md)."
                    )
    return errors


def check_xml_string_parity() -> list[str]:
    strings_dir = REPO_ROOT / "gui/assets/strings"
    locales = {
        "en": strings_dir / "values/strings.xml",
        "vi": strings_dir / "values-vi/strings.xml",
        "ja": strings_dir / "values-ja/strings.xml",
    }
    key_sets: dict[str, set[str]] = {}
    for lang, path in locales.items():
        if not path.exists():
            return [f"Missing localization file: {path.relative_to(REPO_ROOT)}"]
        root = ET.fromstring(path.read_text(encoding="utf-8"))
        key_sets[lang] = {
            elem.attrib["name"]
            for elem in root.findall("string")
            if "name" in elem.attrib
        }

    base_keys = key_sets["en"]
    errors: list[str] = []
    for lang, keys in key_sets.items():
        if lang == "en":
            continue
        missing = sorted(base_keys - keys)
        extra = sorted(keys - base_keys)
        if missing:
            errors.append(
                f"gui/assets/strings/values-{lang}/strings.xml missing keys from values/strings.xml: {', '.join(missing)}"
            )
        if extra:
            errors.append(
                f"gui/assets/strings/values-{lang}/strings.xml has extra keys not in values/strings.xml: {', '.join(extra)}"
            )
    return errors


def main() -> int:
    errors = check_forbidden_patterns() + check_xml_string_parity()
    if errors:
        for err in errors:
            print(f"[FAIL] {err}", file=sys.stderr)
        return 1
    print("[PASS] Repository guardrails passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
