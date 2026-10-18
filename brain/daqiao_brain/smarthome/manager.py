#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import logging
from typing import List, Optional

from ..db import AssistantDB
from ..i18n import t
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
            return False, t("smarthome.not_configured", lang=lang)

        device_id = intent.device_id
        if not device_id:
            return False, t("smarthome.device_not_found", lang=lang)

        device = self.client.get_device(device_id)
        if not device:
            return False, t("smarthome.action_failed", lang=lang, name=device_id)

        action = intent.action
        success = False
        response_text = ""

        if action == "turn_on":
            success = self.client.set_state(device_id, "on")
            if success:
                response_text = t("smarthome.turned_on", lang=lang, name=device.name)
        elif action == "turn_off":
            success = self.client.set_state(device_id, "off")
            if success:
                response_text = t("smarthome.turned_off", lang=lang, name=device.name)
        elif action == "lock":
            success = self.client.set_state(device_id, "locked")
            if success:
                response_text = t("smarthome.locked", lang=lang, name=device.name)
        elif action == "unlock":
            success = self.client.set_state(device_id, "unlocked")
            if success:
                response_text = t("smarthome.unlocked", lang=lang, name=device.name)
        elif action == "query":
            success = True
            if device.device_type == "sensor":
                response_text = t(
                    "smarthome.temp_status",
                    lang=lang,
                    name=device.name,
                    temp=device.state,
                )
            else:
                st_key = (
                    "smarthome.turned_on"
                    if device.state == "on"
                    else "smarthome.turned_off"
                )
                response_text = t(st_key, lang=lang, name=device.name)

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
