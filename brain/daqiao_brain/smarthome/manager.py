#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import logging
from typing import List, Optional

from ..db import AssistantDB
from .client import BaseSmartHomeClient, UnconfiguredSmartHomeClient
from .device import Device
from .parser import SmartHomeIntent

logger = logging.getLogger(__name__)


class SmartHomeManager:
    """Manages smart home client interaction, local SQLite state cache, and natural responses."""

    def __init__(
        self,
        client: Optional[BaseSmartHomeClient] = None,
        db: Optional[AssistantDB] = None,
    ) -> None:
        self.client = client or UnconfiguredSmartHomeClient()
        self.db = db
        self._sync_to_db()

    @property
    def is_configured(self) -> bool:
        return self.client.is_configured

    def _sync_to_db(self) -> None:
        if not self.db or not self.is_configured:
            return
        devices = self.client.list_devices()
        for d in devices:
            self.db.upsert_device(
                device_id=d.id,
                name=d.name,
                device_type=str(d.device_type),
                state=d.state,
                room=d.room,
                attributes=d.attributes,
            )

    def list_devices(self) -> List[Device]:
        return self.client.list_devices()

    def get_device(self, device_id: str) -> Optional[Device]:
        return self.client.get_device(device_id)

    def execute_intent(
        self, intent: SmartHomeIntent, lang: str = "vi"
    ) -> tuple[bool, str]:
        if not self.is_configured:
            msg = (
                "Nhà thông minh chưa được cấu hình. Vui lòng thiết lập kết nối Home Assistant hoặc MQTT trong daqiao.toml."
                if lang == "vi"
                else "Smart home is not configured. Please configure Home Assistant or MQTT in daqiao.toml."
            )
            return False, msg

        device_id = intent.device_id
        if not device_id:
            msg = (
                "Tôi không tìm thấy thiết bị phù hợp."
                if lang == "vi"
                else "Could not identify the target device."
            )
            return False, msg

        device = self.client.get_device(device_id)
        if not device:
            msg = (
                f"Thiết bị {device_id} không phản hồi."
                if lang == "vi"
                else f"Device {device_id} is unavailable."
            )
            return False, msg

        action = intent.action
        success = False
        response_text = ""

        if action == "turn_on":
            success = self.client.set_state(device_id, "on")
            if success:
                response_text = (
                    f"Đã bật {device.name}."
                    if lang == "vi"
                    else f"{device.name} has been turned on."
                )
        elif action == "turn_off":
            success = self.client.set_state(device_id, "off")
            if success:
                response_text = (
                    f"Đã tắt {device.name}."
                    if lang == "vi"
                    else f"{device.name} has been turned off."
                )
        elif action == "lock":
            success = self.client.set_state(device_id, "locked")
            if success:
                response_text = (
                    f"Đã khóa {device.name} an toàn."
                    if lang == "vi"
                    else f"{device.name} is now locked."
                )
        elif action == "unlock":
            success = self.client.set_state(device_id, "unlocked")
            if success:
                response_text = (
                    f"Đã mở khóa {device.name}."
                    if lang == "vi"
                    else f"{device.name} has been unlocked."
                )
        elif action == "query":
            success = True
            if device.device_type == "sensor":
                unit = device.attributes.get("unit", "°C")
                humidity = device.attributes.get("humidity")
                if lang == "vi":
                    hum_str = f", độ ẩm {humidity}%" if humidity else ""
                    response_text = (
                        f"Nhiệt độ hiện tại là {device.state}{unit}{hum_str}."
                    )
                else:
                    hum_str = f" with {humidity}% humidity" if humidity else ""
                    response_text = (
                        f"The current temperature is {device.state}{unit}{hum_str}."
                    )
            else:
                st_vi = "đang bật" if device.state == "on" else "đang tắt"
                st_en = "on" if device.state == "on" else "off"
                response_text = (
                    f"{device.name} hiện {st_vi}."
                    if lang == "vi"
                    else f"{device.name} is currently {st_en}."
                )

        if success and self.db:
            updated_dev = self.client.get_device(device_id)
            if updated_dev:
                self.db.upsert_device(
                    device_id=updated_dev.id,
                    name=updated_dev.name,
                    device_type=str(updated_dev.device_type),
                    state=updated_dev.state,
                    room=updated_dev.room,
                    attributes=updated_dev.attributes,
                )
                self.db.log_smarthome_event(
                    device_id=device_id, action=action, source="voice"
                )

        return success, response_text
