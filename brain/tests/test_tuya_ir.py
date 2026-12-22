#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import tempfile
import unittest
from pathlib import Path

from victoria_brain.config import AppConfig
from victoria_brain.db import AssistantDB
from victoria_brain.smarthome import (
    SmartHomeIntentParser,
    SmartHomeManager,
    TuyaIRClient,
    make_ir_device_id,
)


class _FakeIRDriver:
    def __init__(self, captured_code: str = "BASE64_IR_CODE_ON"):
        self.captured_code = captured_code
        self.sent_codes: list[str] = []

    def send_button(self, code: str) -> None:
        self.sent_codes.append(code)

    def receive_button(self, timeout: int = 15) -> str:
        return self.captured_code


class TestTuyaIR(unittest.TestCase):
    def test_learn_save_blast_and_voice_control(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            driver = _FakeIRDriver("IR_CODE_AC_ON")
            client = TuyaIRClient(
                device_id="bf1234567890",
                local_key="secretkey1234567",
                ip="192.168.1.50",
                version=3.3,
                codes_path=base / "tuya_ir_codes.json",
                driver_factory=lambda *_: driver,
            )
            self.assertTrue(client.is_configured)

            code = client.learn_button(timeout=10)
            self.assertEqual(code, "IR_CODE_AC_ON")

            dev = client.save_device_code(
                name="Bedroom AC",
                device_type="climate",
                room="bedroom",
                action="on",
                code=code,
            )
            self.assertEqual(dev.id, make_ir_device_id("climate", "Bedroom AC"))
            client.save_device_code(
                device_id=dev.id,
                name="Bedroom AC",
                device_type="climate",
                room="bedroom",
                action="off",
                code="IR_CODE_AC_OFF",
            )

            # Reload from disk to verify persistence
            reloaded = TuyaIRClient(
                device_id="bf1234567890",
                local_key="secretkey1234567",
                ip="192.168.1.50",
                codes_path=base / "tuya_ir_codes.json",
                driver_factory=lambda *_: driver,
            )
            db = AssistantDB(db_path=str(base / "victoria.db"))
            mgr = SmartHomeManager(client=reloaded, db=db)

            parser = SmartHomeIntentParser()
            intent = parser.parse("turn on the air conditioner")
            self.assertIsNotNone(intent)
            ok, reply = mgr.execute_intent(intent, lang="en")
            self.assertTrue(ok, reply)
            self.assertEqual(driver.sent_codes, ["IR_CODE_AC_ON"])

            # Single toggle code works for both on and off (e.g. TV/fan remotes)
            tv = reloaded.save_device_code(
                name="Living Room TV",
                device_type="media_player",
                room="living_room",
                action="toggle",
                code="IR_CODE_TV_POWER",
            )
            self.assertTrue(mgr.set_device_state(tv.id, "on"))
            self.assertTrue(mgr.set_device_state(tv.id, "off"))
            self.assertEqual(
                driver.sent_codes[-2:], ["IR_CODE_TV_POWER", "IR_CODE_TV_POWER"]
            )

            self.assertTrue(reloaded.delete_device(tv.id))
            self.assertEqual(len(reloaded.list_devices()), 1)

    def test_config_roundtrip_tuya_ir(self):
        cfg = AppConfig()
        cfg.apply_update(
            {
                "smarthome_provider": "tuya_ir",
                "tuya_device_id": "bf999",
                "tuya_ip": "192.168.1.88",
                "tuya_local_key": "localkey123",
                "tuya_version": 3.4,
            }
        )
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "victoria.toml"
            cfg.save(path)
            loaded = AppConfig.from_file(path)
        self.assertEqual(loaded.smarthome.provider, "tuya_ir")
        self.assertEqual(loaded.smarthome.tuya_device_id, "bf999")
        self.assertEqual(loaded.smarthome.tuya_ip, "192.168.1.88")
        self.assertEqual(loaded.smarthome.tuya_local_key, "localkey123")
        self.assertAlmostEqual(loaded.smarthome.tuya_version, 3.4)

    def test_setup_portal_renders_tuya_ir_section(self):
        from victoria_brain.setup_portal import render_portal_html

        page = render_portal_html(
            {
                "smarthome_provider": "tuya_ir",
                "tuya_device_id": "bf1234",
                "tuya_ip": "192.168.1.50",
                "tuya_version": 3.3,
                "has_tuya_local_key": True,
                "tuya_ir_devices": [
                    {
                        "id": "climate.bedroom_ac",
                        "name": "Bedroom AC",
                        "device_type": "climate",
                        "room": "bedroom",
                        "state": "off",
                        "actions": ["on", "off"],
                    }
                ],
            }
        )
        self.assertIn("Tuya Wi-Fi IR (Local LAN)", page)
        self.assertIn("tuya_device_id", page)
        self.assertIn("Learn from Remote (15s)", page)
        self.assertIn("Bedroom AC", page)

    def test_portal_tuya_ir_delete_removes_db_row(self):
        from victoria_brain.client import DaemonClient
        from victoria_brain.engine import AssistantEngine

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            db = AssistantDB(db_path=str(base / "victoria.db"))
            driver = _FakeIRDriver("IR_CODE_FAN_ON")
            client = TuyaIRClient(
                device_id="bf123",
                local_key="secretkey1234567",
                ip="192.168.1.50",
                codes_path=base / "tuya_ir_codes.json",
                driver_factory=lambda *_: driver,
            )
            mgr = SmartHomeManager(client=client, db=db)
            engine = AssistantEngine(db=db, smarthome_manager=mgr)
            daemon_client = DaemonClient(engine=engine, config=AppConfig())

            ok, _, extra = daemon_client._portal_tuya_ir(
                "learn",
                {
                    "name": "Desk Fan",
                    "device_type": "fan",
                    "room": "bedroom",
                    "action": "on",
                },
            )
            self.assertTrue(ok)
            dev_id = extra["devices"][0]["id"]
            self.assertEqual(len(db.list_devices()), 1)

            ok_del, _, _ = daemon_client._portal_tuya_ir(
                "delete", {"device_id": dev_id}
            )
            self.assertTrue(ok_del)
            self.assertEqual(len(db.list_devices()), 0)

    def test_multi_room_climate_resolution(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            driver = _FakeIRDriver()
            client = TuyaIRClient(
                device_id="bf123",
                local_key="secretkey1234567",
                ip="192.168.1.50",
                codes_path=base / "tuya_ir_codes.json",
                driver_factory=lambda *_: driver,
            )
            client.save_device_code(
                name="Living Room AC",
                device_type="climate",
                room="living_room",
                action="on",
                code="AC_LIVING_ON",
            )
            client.save_device_code(
                name="Bedroom AC",
                device_type="climate",
                room="bedroom",
                action="on",
                code="AC_BEDROOM_ON",
            )
            mgr = SmartHomeManager(client=client, db=AssistantDB(str(base / "d.db")))
            parser = SmartHomeIntentParser()
            ok, _ = mgr.execute_intent(
                parser.parse("turn on the bedroom ac"), lang="en"
            )
            self.assertTrue(ok)
            self.assertEqual(driver.sent_codes, ["AC_BEDROOM_ON"])
            ok2, _ = mgr.execute_intent(
                parser.parse("bật điều hòa phòng khách"), lang="vi"
            )
            self.assertTrue(ok2)
            self.assertEqual(driver.sent_codes, ["AC_BEDROOM_ON", "AC_LIVING_ON"])


if __name__ == "__main__":
    unittest.main()
