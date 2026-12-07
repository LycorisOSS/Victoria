#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Translate missing Daqiao localization keys using GitHub Models."""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
LOCALES_DIR = REPO_ROOT / "brain" / "daqiao_brain" / "i18n" / "locales"
STRINGS_DIR = REPO_ROOT / "gui" / "assets" / "strings"

TARGETS = {
    "vi": ("Vietnamese", "values-vi"),
    "ja": ("Japanese", "values-ja"),
}

API_URL = "https://models.github.ai/inference/chat/completions"
DEFAULT_MODEL = "openai/gpt-4o-mini"


def flatten_dict(data: dict[str, Any], prefix: str = "") -> dict[str, str]:
    out: dict[str, str] = {}
    for k, v in data.items():
        key = f"{prefix}.{k}" if prefix else str(k)
        if isinstance(v, dict):
            out.update(flatten_dict(v, key))
        elif isinstance(v, str):
            out[key] = v
    return out


def set_nested(data: dict[str, Any], dotted_key: str, value: str) -> None:
    parts = dotted_key.split(".")
    cur = data
    for part in parts[:-1]:
        nxt = cur.get(part)
        if not isinstance(nxt, dict):
            nxt = {}
            cur[part] = nxt
        cur = nxt
    cur[parts[-1]] = value


def parse_android_strings(path: Path) -> dict[str, str]:
    if not path.is_file():
        return {}
    tree = ET.parse(path)
    out: dict[str, str] = {}
    for elem in tree.getroot().findall("string"):
        name = elem.attrib.get("name")
        if name:
            out[name] = elem.text or ""
    return out


def write_android_strings(
    path: Path, ordered_keys: list[str], values: dict[str, str]
) -> None:
    root = ET.Element("resources")
    for key in ordered_keys:
        if key in values:
            el = ET.SubElement(root, "string", {"name": key})
            el.text = values[key]
    ET.indent(root, space="    ")
    xml_bytes = ET.tostring(root, encoding="utf-8", xml_declaration=True)
    path.write_bytes(xml_bytes + b"\n")


def translate_batch(
    items: dict[str, str],
    target_lang_name: str,
    token: str,
    model: str,
) -> dict[str, str]:
    if not items:
        return {}
    prompt = (
        f"Translate the following UI/assistant strings from English to {target_lang_name}. "
        "Return ONLY a valid JSON object mapping each key to its translated string. "
        "Preserve all {placeholders}, escape sequences like \\n, and brand names "
        "(Daqiao, Spotify, Soloist, Home Assistant, Kodi, Google, GUI, Piper, Whisper) verbatim."
    )
    payload = {
        "model": model,
        "temperature": 0.2,
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": prompt},
            {
                "role": "user",
                "content": json.dumps(items, ensure_ascii=False, indent=2),
            },
        ],
    }
    req = urllib.request.Request(
        API_URL,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=60) as resp:
        body = json.loads(resp.read().decode("utf-8"))
    content = body["choices"][0]["message"]["content"]
    translated = json.loads(content)
    if not isinstance(translated, dict):
        raise ValueError("Model response was not a JSON object")
    return {k: str(v) for k, v in translated.items() if k in items}


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Translate missing Daqiao i18n strings"
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="Report missing keys only"
    )
    parser.add_argument(
        "--model", default=os.environ.get("GITHUB_MODELS_MODEL", DEFAULT_MODEL)
    )
    args = parser.parse_args()

    token = os.environ.get("GITHUB_TOKEN", "").strip()
    if not args.dry_run and not token:
        print(
            "[ERROR] GITHUB_TOKEN is required unless --dry-run is set", file=sys.stderr
        )
        return 1

    en_json_path = LOCALES_DIR / "en.json"
    en_json_data = json.loads(en_json_path.read_text(encoding="utf-8"))
    en_flat = flatten_dict(en_json_data)

    en_xml_path = STRINGS_DIR / "values" / "strings.xml"
    en_xml_map = parse_android_strings(en_xml_path)
    en_xml_keys = list(en_xml_map.keys())

    changed = False
    for lang_code, (lang_name, values_dir) in TARGETS.items():
        # 1. Python JSON locales
        locale_path = LOCALES_DIR / f"{lang_code}.json"
        locale_data = json.loads(locale_path.read_text(encoding="utf-8"))
        locale_flat = flatten_dict(locale_data)
        missing_json = {k: v for k, v in en_flat.items() if k not in locale_flat}
        if missing_json:
            print(f"[INFO] {locale_path.name}: {len(missing_json)} missing key(s)")
            if not args.dry_run:
                translated = translate_batch(missing_json, lang_name, token, args.model)
                for k, v in translated.items():
                    set_nested(locale_data, k, v)
                locale_path.write_text(
                    json.dumps(locale_data, ensure_ascii=False, indent=2) + "\n",
                    encoding="utf-8",
                )
                changed = True

        # 2. Flutter Android-style XML strings
        xml_path = STRINGS_DIR / values_dir / "strings.xml"
        xml_map = parse_android_strings(xml_path)
        missing_xml = {k: v for k, v in en_xml_map.items() if k not in xml_map}
        if missing_xml:
            print(f"[INFO] {values_dir}/strings.xml: {len(missing_xml)} missing key(s)")
            if not args.dry_run:
                translated = translate_batch(missing_xml, lang_name, token, args.model)
                xml_map.update(translated)
                write_android_strings(xml_path, en_xml_keys, xml_map)
                changed = True

    if not changed:
        print("[PASS] All localization files are up to date")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except urllib.error.HTTPError as exc:
        print(
            f"[ERROR] GitHub Models API error {exc.code}: {exc.read().decode('utf-8', 'replace')}",
            file=sys.stderr,
        )
        raise SystemExit(1)
