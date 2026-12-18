#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Standalone Local LAN Tuya Wi-Fi IR blaster client with local IR code storage."""

import json
import logging
import os
import re
import threading
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from .client import BaseSmartHomeClient
from .device import SUPPORTED_DEVICE_DOMAINS, Device

logger = logging.getLogger(__name__)

_SLUG_RE = re.compile(r"[^a-z0-9]+")


def make_ir_device_id(device_type: str, name: str) -> str:
    domain = (device_type or "switch").strip().lower()
    if domain not in SUPPORTED_DEVICE_DOMAINS:
        domain = "switch"
    slug = _SLUG_RE.sub("_", (name or "device").strip().lower()).strip("_") or "device"
    return f"{domain}.{slug}"


def _default_tuya_driver_factory(
    device_id: str, ip: str, local_key: str, version: float
) -> Any:
    try:
        from tinytuya import Contrib  # type: ignore
    except Exception as exc:
        raise RuntimeError(
            "tinytuya is not installed; install tinytuya to control Tuya IR blasters"
        ) from exc
    dev = Contrib.IRRemoteControlDevice(
        dev_id=device_id,
        address=ip or "Auto",
        local_key=local_key,
        version=float(version),
    )
    dev.set_socketTimeout(5.0)
    return dev


class TuyaIRClient(BaseSmartHomeClient):
    """Offline-capable Tuya Wi-Fi IR blaster over local LAN via tinytuya."""

    def __init__(
        self,
        device_id: str,
        local_key: str,
        ip: str = "Auto",
        version: float = 3.3,
        codes_path: Optional[Path] = None,
        driver_factory: Optional[Callable[[str, str, str, float], Any]] = None,
    ) -> None:
        self.device_id = (device_id or "").strip()
        self.local_key = (local_key or "").strip()
        self.ip = (ip or "Auto").strip() or "Auto"
        self.version = float(version or 3.3)
        self.codes_path = codes_path or Path("/var/lib/daqiao/tuya_ir_codes.json")
        self._driver_factory = driver_factory or _default_tuya_driver_factory
        self._lock = threading.Lock()
        self._devices: Dict[str, Dict[str, Any]] = {}
        self._load_codes()

    @property
    def is_configured(self) -> bool:
        return bool(self.device_id and self.local_key)

    def _load_codes(self) -> None:
        if not self.codes_path.is_file():
            self._devices = {}
            return
        try:
            raw = json.loads(self.codes_path.read_text(encoding="utf-8"))
            items = raw.get("devices") if isinstance(raw, dict) else []
            loaded: Dict[str, Dict[str, Any]] = {}
            if isinstance(items, list):
                for entry in items:
                    if not isinstance(entry, dict) or not entry.get("id"):
                        continue
                    dev_id = str(entry["id"])
                    codes = entry.get("codes")
                    loaded[dev_id] = {
                        "id": dev_id,
                        "name": str(entry.get("name") or dev_id),
                        "device_type": str(entry.get("device_type") or "switch"),
                        "room": str(entry.get("room") or "living_room"),
                        "state": str(entry.get("state") or "off"),
                        "codes": dict(codes) if isinstance(codes, dict) else {},
                    }
            self._devices = loaded
        except Exception as exc:
            logger.warning(
                "Failed to load Tuya IR codes from %s: %s", self.codes_path, exc
            )
            self._devices = {}

    def _persist_codes_locked(self) -> None:
        self.codes_path.parent.mkdir(parents=True, exist_ok=True)
        payload = {"devices": list(self._devices.values())}
        tmp = self.codes_path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(payload, indent=2), encoding="utf-8")
        os.replace(tmp, self.codes_path)

    def _entry_to_device(self, entry: Dict[str, Any]) -> Device:
        codes = entry.get("codes") or {}
        return Device(
            id=str(entry["id"]),
            name=str(entry["name"]),
            device_type=str(entry.get("device_type") or "switch"),
            state=str(entry.get("state") or "off"),
            room=str(entry.get("room") or "living_room"),
            attributes={
                "provider": "tuya_ir",
                "learned_actions": sorted(codes.keys()),
            },
        )

    def list_devices(self) -> List[Device]:
        with self._lock:
            return [self._entry_to_device(entry) for entry in self._devices.values()]

    def list_raw_devices(self) -> List[Dict[str, Any]]:
        with self._lock:
            return [
                {
                    "id": e["id"],
                    "name": e["name"],
                    "device_type": e["device_type"],
                    "room": e["room"],
                    "state": e["state"],
                    "actions": sorted((e.get("codes") or {}).keys()),
                }
                for e in self._devices.values()
            ]

    def get_device(self, device_id: str) -> Optional[Device]:
        with self._lock:
            entry = self._devices.get(device_id)
            if entry:
                return self._entry_to_device(entry)
            # Match by domain fallback when voice parser targets a generic ID
            # like "climate.ac" or "fan.living_room".
            domain = device_id.split(".", 1)[0] if "." in device_id else ""
            if domain:
                for candidate in self._devices.values():
                    if candidate.get("device_type") == domain:
                        return self._entry_to_device(candidate)
            return None

    def _resolve_entry_locked(self, device_id: str) -> Optional[Dict[str, Any]]:
        if device_id in self._devices:
            return self._devices[device_id]
        domain = device_id.split(".", 1)[0] if "." in device_id else ""
        if domain:
            for candidate in self._devices.values():
                if candidate.get("device_type") == domain:
                    return candidate
        return None

    def _connect_driver(self) -> Any:
        if not self.is_configured:
            raise RuntimeError("Tuya IR blaster is not configured")
        return self._driver_factory(
            self.device_id, self.ip, self.local_key, self.version
        )

    def set_state(self, device_id: str, state: str, **kwargs: Any) -> bool:
        if not self.is_configured:
            return False
        with self._lock:
            entry = self._resolve_entry_locked(device_id)
            if not entry:
                return False
            codes = entry.get("codes") or {}
            code = codes.get(state) or codes.get("toggle")
            if not code:
                logger.warning(
                    "No learned IR code for %s action '%s'", entry["id"], state
                )
                return False
            target_id = entry["id"]

        try:
            driver = self._connect_driver()
            driver.send_button(code)
        except Exception as exc:
            logger.warning("Tuya IR blast failed for %s: %s", target_id, exc)
            return False

        with self._lock:
            if target_id in self._devices:
                self._devices[target_id]["state"] = state
                try:
                    self._persist_codes_locked()
                except OSError as exc:
                    logger.warning("Failed to persist Tuya IR state: %s", exc)
        return True

    def learn_button(self, timeout: float = 15.0) -> str:
        """Put the Tuya IR blaster into learn mode and return the captured base64 IR code."""
        driver = self._connect_driver()
        captured = driver.receive_button(timeout=int(max(3, min(30, timeout))))
        if not captured or not isinstance(captured, str):
            raise RuntimeError("No IR signal received before timeout")
        return captured.strip()

    def save_device_code(
        self,
        *,
        name: str,
        device_type: str,
        room: str,
        action: str,
        code: str,
        device_id: Optional[str] = None,
    ) -> Device:
        cleaned_action = (action or "toggle").strip().lower()
        if cleaned_action not in ("on", "off", "toggle"):
            raise ValueError("Action must be on, off, or toggle")
        cleaned_code = (code or "").strip()
        if not cleaned_code:
            raise ValueError("IR code cannot be empty")
        domain = (device_type or "switch").strip().lower()
        if domain not in SUPPORTED_DEVICE_DOMAINS:
            domain = "switch"
        dev_id = (device_id or "").strip() or make_ir_device_id(domain, name)
        with self._lock:
            entry = self._devices.get(
                dev_id,
                {
                    "id": dev_id,
                    "name": (name or dev_id).strip(),
                    "device_type": domain,
                    "room": (room or "living_room").strip() or "living_room",
                    "state": "off",
                    "codes": {},
                },
            )
            entry["name"] = (name or entry["name"]).strip()
            entry["device_type"] = domain
            entry["room"] = (room or entry["room"]).strip() or "living_room"
            entry["codes"][cleaned_action] = cleaned_code
            self._devices[dev_id] = entry
            self._persist_codes_locked()
            return self._entry_to_device(entry)

    def delete_device(self, device_id: str) -> bool:
        with self._lock:
            if device_id not in self._devices:
                return False
            del self._devices[device_id]
            self._persist_codes_locked()
            return True
