#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import logging
import urllib.error
import urllib.request
from abc import ABC, abstractmethod
from typing import Any, Dict, List, Optional

from .device import Device, DeviceType

logger = logging.getLogger(__name__)


class BaseSmartHomeClient(ABC):
    @property
    def is_configured(self) -> bool:
        return True

    @abstractmethod
    def list_devices(self) -> List[Device]:
        pass

    @abstractmethod
    def get_device(self, device_id: str) -> Optional[Device]:
        pass

    @abstractmethod
    def set_state(self, device_id: str, state: str, **kwargs: Any) -> bool:
        pass


class UnconfiguredSmartHomeClient(BaseSmartHomeClient):
    """Fallback client when smart home integration is not configured."""

    @property
    def is_configured(self) -> bool:
        return False

    def list_devices(self) -> List[Device]:
        return []

    def get_device(self, device_id: str) -> Optional[Device]:
        return None

    def set_state(self, device_id: str, state: str, **kwargs: Any) -> bool:
        return False


class MockSmartHomeClient(BaseSmartHomeClient):
    """In-memory mock smart home client for offline thesis demos and testing."""

    def __init__(self) -> None:
        self._devices: Dict[str, Device] = {
            "light.living_room": Device(
                id="light.living_room",
                name="Living Room Light",
                device_type=DeviceType.LIGHT,
                state="off",
                room="living_room",
                attributes={"brightness": 100},
            ),
            "light.bedroom": Device(
                id="light.bedroom",
                name="Bedroom Light",
                device_type=DeviceType.LIGHT,
                state="off",
                room="bedroom",
                attributes={"brightness": 80},
            ),
            "light.kitchen": Device(
                id="light.kitchen",
                name="Kitchen Light",
                device_type=DeviceType.LIGHT,
                state="off",
                room="kitchen",
                attributes={"brightness": 100},
            ),
            "climate.ac": Device(
                id="climate.ac",
                name="Air Conditioner",
                device_type=DeviceType.CLIMATE,
                state="off",
                room="living_room",
                attributes={"target_temperature": 24, "current_temperature": 27},
            ),
            "lock.front_door": Device(
                id="lock.front_door",
                name="Front Door Lock",
                device_type=DeviceType.LOCK,
                state="locked",
                room="entrance",
            ),
            "sensor.temperature": Device(
                id="sensor.temperature",
                name="Indoor Temperature",
                device_type=DeviceType.SENSOR,
                state="26.5",
                room="living_room",
                attributes={"unit": "°C", "humidity": 60},
            ),
        }

    def list_devices(self) -> List[Device]:
        return list(self._devices.values())

    def get_device(self, device_id: str) -> Optional[Device]:
        return self._devices.get(device_id)

    def set_state(self, device_id: str, state: str, **kwargs: Any) -> bool:
        dev = self._devices.get(device_id)
        if not dev:
            return False
        dev.state = state
        dev.attributes.update(kwargs)
        return True


class HomeAssistantClient(BaseSmartHomeClient):
    """Client for Home Assistant REST API."""

    def __init__(
        self, base_url: str = "http://localhost:8123", token: str = ""
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.token = token
        self._headers = {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        }

    @property
    def is_configured(self) -> bool:
        return bool(self.token)

    def _request(
        self, endpoint: str, data: Optional[Dict[str, Any]] = None, method: str = "GET"
    ) -> Optional[Any]:
        url = f"{self.base_url}{endpoint}"
        req_data = json.dumps(data).encode("utf-8") if data is not None else None
        req = urllib.request.Request(
            url, data=req_data, headers=self._headers, method=method
        )
        try:
            with urllib.request.urlopen(req, timeout=3.0) as resp:
                if resp.status in (200, 201):
                    return json.loads(resp.read().decode("utf-8"))
        except Exception as e:
            logger.warning("Home Assistant request failed for %s: %s", url, e)
        return None

    def list_devices(self) -> List[Device]:
        data = self._request("/api/states")
        if not isinstance(data, list):
            return []
        devices = []
        for item in data:
            entity_id = item.get("entity_id", "")
            domain = entity_id.split(".")[0] if "." in entity_id else "switch"
            attrs = item.get("attributes", {})
            friendly_name = attrs.get("friendly_name", entity_id)
            devices.append(
                Device(
                    id=entity_id,
                    name=friendly_name,
                    device_type=domain,
                    state=str(item.get("state", "unknown")),
                    room=attrs.get("area_id", "general"),
                    attributes=attrs,
                )
            )
        return devices

    def get_device(self, device_id: str) -> Optional[Device]:
        data = self._request(f"/api/states/{device_id}")
        if not isinstance(data, dict):
            return None
        attrs = data.get("attributes", {})
        domain = device_id.split(".")[0] if "." in device_id else "switch"
        return Device(
            id=device_id,
            name=attrs.get("friendly_name", device_id),
            device_type=domain,
            state=str(data.get("state", "unknown")),
            room=attrs.get("area_id", "general"),
            attributes=attrs,
        )

    def set_state(self, device_id: str, state: str, **kwargs: Any) -> bool:
        domain = device_id.split(".")[0] if "." in device_id else "homeassistant"
        service = "turn_on" if state in ("on", "open", "unlocked") else "turn_off"
        if domain == "lock":
            service = "lock" if state == "locked" else "unlock"

        payload = {"entity_id": device_id, **kwargs}
        res = self._request(
            f"/api/services/{domain}/{service}", data=payload, method="POST"
        )
        return res is not None


class MQTTClient(BaseSmartHomeClient):
    """Lightweight MQTT-based smart home client."""

    def __init__(
        self,
        host: str = "localhost",
        port: int = 1883,
        topic_prefix: str = "daqiao/home",
    ) -> None:
        self.host = host
        self.port = port
        self.topic_prefix = topic_prefix.rstrip("/")
        self._cache: Dict[str, Device] = {}

    @property
    def is_configured(self) -> bool:
        return bool(self.host and self.host not in ("", "none"))

    def list_devices(self) -> List[Device]:
        return list(self._cache.values())

    def get_device(self, device_id: str) -> Optional[Device]:
        return self._cache.get(device_id)

    def set_state(self, device_id: str, state: str, **kwargs: Any) -> bool:
        if device_id in self._cache:
            self._cache[device_id].state = state
            self._cache[device_id].attributes.update(kwargs)
        # In a real environment, this publishes to self.topic_prefix/{device_id}/set
        logger.info(
            "MQTT command: topic=%s/%s/set payload=%s",
            self.topic_prefix,
            device_id,
            state,
        )
        return True
