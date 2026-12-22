#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Dict

SUPPORTED_DEVICE_DOMAINS = {
    "light",
    "switch",
    "climate",
    "fan",
    "lock",
    "sensor",
    "cover",
    "media_player",
}


class DeviceType(str, Enum):
    LIGHT = "light"
    SWITCH = "switch"
    CLIMATE = "climate"
    FAN = "fan"
    LOCK = "lock"
    SENSOR = "sensor"


@dataclass
class Device:
    id: str
    name: str
    device_type: DeviceType | str
    state: str = "off"
    room: str = "general"
    attributes: Dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> Dict[str, Any]:
        return {
            "id": self.id,
            "name": self.name,
            "device_type": str(self.device_type),
            "state": self.state,
            "room": self.room,
            "attributes": self.attributes,
        }

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "Device":
        return cls(
            id=data["id"],
            name=data["name"],
            device_type=data.get("device_type", "switch"),
            state=data.get("state", "off"),
            room=data.get("room", "general"),
            attributes=data.get("attributes", {}),
        )
