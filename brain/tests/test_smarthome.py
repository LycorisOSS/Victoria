#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import os
import tempfile
import unittest
from unittest.mock import patch

from victoria_brain.db import AssistantDB
from victoria_brain.engine import AssistantEngine
from victoria_brain.llm import MultiProviderRouter, OllamaProvider
from victoria_brain.smarthome import (
    HomeAssistantClient,
    SmartHomeIntentParser,
    SmartHomeManager,
    UnconfiguredSmartHomeClient,
)


class TestSmartHome(unittest.TestCase):
    def setUp(self):
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.db_path = os.path.join(self.tmp_dir.name, "test_smarthome.db")
        self.db = AssistantDB(self.db_path)
        self.client = HomeAssistantClient(
            base_url="http://localhost:8123", token="test_token"
        )

        self.last_service = None
        self.ha_state_map = {
            "light.living_room": "off",
            "light.bedroom": "off",
            "climate.ac": "off",
            "lock.front_door": "locked",
            "sensor.temperature": "26.5",
        }

        with patch.object(self.client, "_request", side_effect=self._mock_ha_api):
            self.manager = SmartHomeManager(client=self.client, db=self.db)
        self.parser = SmartHomeIntentParser()

    def tearDown(self):
        self.tmp_dir.cleanup()

    def _mock_ha_api(self, endpoint, data=None, method="GET"):
        if endpoint == "/api/states":
            return [
                {
                    "entity_id": "light.living_room",
                    "state": self.ha_state_map["light.living_room"],
                    "attributes": {"friendly_name": "Living Room Light"},
                },
                {
                    "entity_id": "light.bedroom",
                    "state": self.ha_state_map["light.bedroom"],
                    "attributes": {"friendly_name": "Bedroom Light"},
                },
                {
                    "entity_id": "climate.ac",
                    "state": self.ha_state_map["climate.ac"],
                    "attributes": {
                        "friendly_name": "Air Conditioner",
                        "target_temperature": 24,
                    },
                },
                {
                    "entity_id": "lock.front_door",
                    "state": self.ha_state_map["lock.front_door"],
                    "attributes": {"friendly_name": "Front Door Lock"},
                },
                {
                    "entity_id": "sensor.temperature",
                    "state": self.ha_state_map["sensor.temperature"],
                    "attributes": {
                        "friendly_name": "Indoor Temperature",
                        "unit_of_measurement": "°C",
                    },
                },
            ]
        elif endpoint.startswith("/api/services/"):
            self.last_service = {"endpoint": endpoint, "data": data or {}}
            parts = endpoint.replace("/api/services/", "").split("/")
            if len(parts) == 2 and data and "entity_id" in data:
                _, service = parts
                dev_id = data["entity_id"]
                if service == "turn_on":
                    self.ha_state_map[dev_id] = "on"
                elif service == "turn_off":
                    self.ha_state_map[dev_id] = "off"
                elif service == "lock":
                    self.ha_state_map[dev_id] = "locked"
                elif service == "unlock":
                    self.ha_state_map[dev_id] = "unlocked"
            return {"success": True}
        elif endpoint.startswith("/api/states/"):
            entity_id = endpoint.replace("/api/states/", "")
            if entity_id not in self.ha_state_map:
                return None
            names = {
                "light.living_room": "Living Room Light",
                "light.bedroom": "Bedroom Light",
                "climate.ac": "Air Conditioner",
                "lock.front_door": "Front Door Lock",
                "sensor.temperature": "Indoor Temperature",
            }
            return {
                "entity_id": entity_id,
                "state": self.ha_state_map[entity_id],
                "attributes": {"friendly_name": names.get(entity_id, entity_id)},
            }
        return {"success": True}

    def test_parser_english(self):
        intent = self.parser.parse("turn on the living room light")
        self.assertIsNotNone(intent)
        self.assertEqual(intent.action, "turn_on")
        self.assertEqual(intent.device_id, "light.living_room")

        intent_off = self.parser.parse("switch off bedroom light")
        self.assertIsNotNone(intent_off)
        self.assertEqual(intent_off.action, "turn_off")
        self.assertEqual(intent_off.device_id, "light.bedroom")

        intent_temp = self.parser.parse("what is the current temperature")
        self.assertIsNotNone(intent_temp)
        self.assertEqual(intent_temp.action, "query")
        self.assertEqual(intent_temp.device_id, "sensor.temperature")

    def test_parser_vietnamese_accented_and_unaccented(self):
        # Accented
        intent_vi = self.parser.parse("bật đèn phòng khách")
        self.assertIsNotNone(intent_vi)
        self.assertEqual(intent_vi.action, "turn_on")
        self.assertEqual(intent_vi.device_id, "light.living_room")

        # Unaccented (Whisper without diacritics or user typing fast)
        intent_no_accent = self.parser.parse("tat den phong ngu")
        self.assertIsNotNone(intent_no_accent)
        self.assertEqual(intent_no_accent.action, "turn_off")
        self.assertEqual(intent_no_accent.device_id, "light.bedroom")

        # AC / Climate
        intent_ac = self.parser.parse("bật điều hòa")
        self.assertIsNotNone(intent_ac)
        self.assertEqual(intent_ac.action, "turn_on")
        self.assertEqual(intent_ac.device_id, "climate.ac")

        # Lock
        intent_lock = self.parser.parse("khóa cửa chính")
        self.assertIsNotNone(intent_lock)
        self.assertEqual(intent_lock.action, "lock")
        self.assertEqual(intent_lock.device_id, "lock.front_door")

    def test_home_assistant_client(self):
        self.assertTrue(self.client.is_configured)
        with patch.object(self.client, "_request", side_effect=self._mock_ha_api):
            devices = self.client.list_devices()
            self.assertEqual(len(devices), 5)
            self.assertEqual(devices[0].name, "Living Room Light")

            dev = self.client.get_device("light.bedroom")
            self.assertIsNotNone(dev)
            self.assertEqual(dev.name, "Bedroom Light")

            ok = self.client.set_state("light.bedroom", "on")
            self.assertTrue(ok)

    def test_manager_execution_and_db_sync(self):
        intent = self.parser.parse("bật đèn phòng khách")
        with patch.object(self.client, "_request", side_effect=self._mock_ha_api):
            success, reply = self.manager.execute_intent(intent, lang="vi")
            self.assertTrue(success)
            self.assertIn("Đã bật Living Room Light", reply)

        # Verify device state in SQLite db
        db_dev = self.db.get_device("light.living_room")
        self.assertIsNotNone(db_dev)
        self.assertEqual(db_dev["state"], "on")

        # Verify event log in SQLite db
        events = self.db.get_recent_smarthome_events(limit=5)
        self.assertGreaterEqual(len(events), 1)
        self.assertEqual(events[0]["device_id"], "light.living_room")
        self.assertEqual(events[0]["action"], "turn_on")

    def test_direct_device_command_targets_exact_entity(self):
        from victoria_brain.client import DaemonClient
        from victoria_brain.protocol import IPCMessage

        self.ha_state_map["switch.office_plug"] = "off"
        engine = AssistantEngine(db=self.db, smarthome_manager=self.manager)
        client = DaemonClient(engine=engine)

        with patch.object(self.client, "_request", side_effect=self._mock_ha_api):
            client._handle_message(
                IPCMessage(
                    "device_command",
                    {"device_id": "switch.office_plug", "state": "on"},
                )
            )
            self.assertEqual(self.manager.get_device("switch.office_plug").state, "on")
            self.assertEqual(self.db.get_device("switch.office_plug")["state"], "on")

            self.assertFalse(self.manager.set_device_state("sensor.temperature", "on"))
            self.assertFalse(self.manager.set_device_state("light.missing", "on"))
        client.stop()

    def test_direct_brightness_command(self):
        from victoria_brain.client import DaemonClient
        from victoria_brain.protocol import IPCMessage

        self.ha_state_map["light.kitchen"] = "on"
        engine = AssistantEngine(db=self.db, smarthome_manager=self.manager)
        client = DaemonClient(engine=engine)

        with patch.object(self.client, "_request", side_effect=self._mock_ha_api):
            client._handle_message(
                IPCMessage(
                    "device_command",
                    {
                        "device_id": "light.kitchen",
                        "state": "on",
                        "brightness": 40,
                    },
                )
            )
            self.assertEqual(self.last_service["data"]["brightness_pct"], 40)
            self.assertEqual(self.manager.get_device("light.kitchen").state, "on")

            client._apply_device_command(
                {
                    "device_id": "light.kitchen",
                    "state": "on",
                    "brightness": 140,
                }
            )
            self.assertEqual(self.last_service["data"]["brightness_pct"], 100)

            client._apply_device_command(
                {
                    "device_id": "light.kitchen",
                    "state": "off",
                    "brightness": 50,
                }
            )
            self.assertNotIn("brightness_pct", self.last_service["data"])
        client.stop()

    def test_engine_smarthome_voice_flow(self):
        router = MultiProviderRouter([OllamaProvider()])
        engine = AssistantEngine(
            db=self.db, router=router, smarthome_manager=self.manager
        )

        with patch.object(self.client, "_request", side_effect=self._mock_ha_api):
            res = engine.process_query("bật đèn phòng khách")
            self.assertEqual(res.source, "hook")
            self.assertIn("Đã bật Living Room Light", res.response)

            res_en = engine.process_query("turn off the living room light")
            self.assertEqual(res_en.source, "hook")
            self.assertIn("Turned off", res_en.response)

            res_sensor = engine.process_query("nhiệt độ bây giờ là bao nhiêu")
            self.assertEqual(res_sensor.source, "hook")
            self.assertIn("26.5°C", res_sensor.response)

    def test_unconfigured_smarthome_flow(self):
        unconf_client = UnconfiguredSmartHomeClient()
        self.assertFalse(unconf_client.is_configured)
        self.assertEqual(len(unconf_client.list_devices()), 0)

        manager = SmartHomeManager(client=unconf_client, db=self.db)
        self.assertFalse(manager.is_configured)

        router = MultiProviderRouter([OllamaProvider()])
        engine = AssistantEngine(db=self.db, router=router, smarthome_manager=manager)

        res_vi = engine.process_query("bật đèn phòng khách")
        self.assertEqual(res_vi.source, "hook")
        self.assertIn("chưa được cấu hình", res_vi.response)

        res_en = engine.process_query("turn on the light")
        self.assertEqual(res_en.source, "hook")
        self.assertIn("not configured", res_en.response)

    def test_smarthome_hardening_nulls_boundaries_and_lock_query(self):
        from victoria_brain.smarthome.client import Device
        from victoria_brain.smarthome.live import HomeAssistantLiveClient
        from victoria_brain.smarthome.parser import SmartHomeIntent

        self.assertIsNone(self.parser.parse("Turn off the machine"))
        self.assertIsNone(self.parser.parse("Status of the garden"))

        with patch.object(
            self.client,
            "_request",
            return_value=[
                {"entity_id": "light.test", "state": "on", "attributes": None}
            ],
        ):
            devs = self.client.list_devices()
            self.assertEqual(len(devs), 1)
            self.assertEqual(devs[0].name, "light.test")

        live = HomeAssistantLiveClient("http://ha.local", "tok", lambda *_: None)
        live._handle_event("not-a-dict")  # type: ignore[arg-type]

        lock = Device(
            id="lock.front_door",
            name="Front Door",
            device_type="lock",
            state="locked",
            room="entrance",
        )
        with patch.object(self.client, "get_device", return_value=lock):
            ok, reply = self.manager.execute_intent(
                SmartHomeIntent(
                    action="query",
                    device_id="lock.front_door",
                    device_type="lock",
                    room="entrance",
                    raw_query="is the front door locked?",
                ),
                lang="en",
            )
            self.assertTrue(ok)
            self.assertIn("Locked", reply)

    def test_failed_action_returns_error_message_and_cover_uses_cover_services(self):
        from victoria_brain.smarthome.parser import SmartHomeIntent

        with patch.object(self.client, "_request", return_value=None):
            ok, reply = self.manager.execute_intent(
                SmartHomeIntent(
                    action="turn_on",
                    device_id="light.living_room",
                    device_type="light",
                    room="living",
                    raw_query="turn on living room light",
                ),
                lang="en",
            )
            self.assertFalse(ok)
            self.assertTrue(bool(reply.strip()))

        with patch.object(self.client, "_request", return_value={}) as req:
            self.assertTrue(self.client.set_state("cover.blinds", "open"))
            self.assertIn("/api/services/cover/open_cover", req.call_args.args[0])
            self.assertTrue(self.client.set_state("cover.blinds", "closed"))
            self.assertIn("/api/services/cover/close_cover", req.call_args.args[0])


if __name__ == "__main__":
    unittest.main()
