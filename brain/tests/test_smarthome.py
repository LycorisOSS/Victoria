#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import os
import tempfile
import unittest

from daqiao_brain.db import AssistantDB
from daqiao_brain.engine import AssistantEngine
from daqiao_brain.llm import MockLocalProvider, MultiProviderRouter
from daqiao_brain.smarthome import (
    MockSmartHomeClient,
    SmartHomeIntentParser,
    SmartHomeManager,
    UnconfiguredSmartHomeClient,
)


class TestSmartHome(unittest.TestCase):
    def setUp(self):
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.db_path = os.path.join(self.tmp_dir.name, "test_smarthome.db")
        self.db = AssistantDB(self.db_path)
        self.client = MockSmartHomeClient()
        self.manager = SmartHomeManager(client=self.client, db=self.db)
        self.parser = SmartHomeIntentParser()

    def tearDown(self):
        self.tmp_dir.cleanup()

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

    def test_manager_execution_and_db_sync(self):
        intent = self.parser.parse("bật đèn phòng khách")
        success, reply = self.manager.execute_intent(intent, lang="vi")
        self.assertTrue(success)
        self.assertIn("Đã bật Living Room Light", reply)

        # Verify device state in memory client
        dev = self.client.get_device("light.living_room")
        self.assertIsNotNone(dev)
        self.assertEqual(dev.state, "on")

        # Verify device state in SQLite db
        db_dev = self.db.get_device("light.living_room")
        self.assertIsNotNone(db_dev)
        self.assertEqual(db_dev["state"], "on")

        # Verify event log in SQLite db
        events = self.db.get_recent_smarthome_events(limit=5)
        self.assertGreaterEqual(len(events), 1)
        self.assertEqual(events[0]["device_id"], "light.living_room")
        self.assertEqual(events[0]["action"], "turn_on")

    def test_engine_smarthome_voice_flow(self):
        router = MultiProviderRouter([MockLocalProvider()])
        engine = AssistantEngine(
            db=self.db, router=router, smarthome_manager=self.manager
        )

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

        router = MultiProviderRouter([MockLocalProvider()])
        engine = AssistantEngine(db=self.db, router=router, smarthome_manager=manager)

        res_vi = engine.process_query("bật đèn phòng khách")
        self.assertEqual(res_vi.source, "hook")
        self.assertIn("chưa được cấu hình", res_vi.response)

        res_en = engine.process_query("turn on the light")
        self.assertEqual(res_en.source, "hook")
        self.assertIn("not configured", res_en.response)


if __name__ == "__main__":
    unittest.main()
