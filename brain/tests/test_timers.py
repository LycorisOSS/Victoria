#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import tempfile
import threading
import time
import unittest

from victoria_brain.db import AssistantDB
from victoria_brain.engine import AssistantEngine
from victoria_brain.timers import AlarmScheduler, format_duration, parse_duration


class TestTimers(unittest.TestCase):
    def setUp(self):
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.db = AssistantDB(db_path=f"{self.tmp_dir.name}/timers.db")
        self.engine = AssistantEngine(db=self.db)

    def tearDown(self):
        self.db.close()
        self.tmp_dir.cleanup()

    def test_parse_durations(self):
        self.assertEqual(parse_duration("set a timer for 5 minutes"), 300)
        self.assertEqual(parse_duration("timer 1 hour 30 minutes"), 5400)
        self.assertEqual(parse_duration("set a timer for 1.5 minutes"), 90)
        self.assertEqual(parse_duration("hẹn giờ 10 phút"), 600)
        self.assertEqual(parse_duration("hen gio 30 giay"), 30)
        self.assertEqual(parse_duration("half an hour"), 1800)
        self.assertIsNone(parse_duration("set a timer"))

    def test_format_duration(self):
        self.assertEqual(format_duration(300), "5 minutes")
        self.assertEqual(format_duration(90), "1 minute 30 seconds")
        self.assertEqual(format_duration(5400, "vi"), "1 giờ 30 phút")
        self.assertEqual(format_duration(5400, "ja"), "1時間30分")

    def test_set_and_cancel_timer(self):
        result = self.engine.process_query("set a timer for 5 minutes")
        self.assertEqual(result.source, "hook")
        self.assertIn("Timer set for 5 minutes", result.response)
        self.assertEqual(len(self.db.get_pending_alarms()), 1)

        cancel = self.engine.process_query("cancel the timer")
        self.assertEqual(cancel.source, "hook")
        self.assertEqual(len(self.db.get_pending_alarms()), 0)
        self.assertIn("Cancelled 1", cancel.response)

    def test_vietnamese_timer(self):
        result = self.engine.process_query("hẹn giờ 2 phút")
        self.assertEqual(result.source, "hook")
        self.assertIn("2 phút", result.response)
        self.assertEqual(len(self.db.get_pending_alarms()), 1)

    def test_list_and_remaining(self):
        self.engine.process_query("set a timer for 5 minutes")
        listing = self.engine.process_query("list timers")
        self.assertEqual(listing.source, "hook")
        self.assertIn("Active timers", listing.response)

        remaining = self.engine.process_query("how much time is left")
        self.assertEqual(remaining.source, "hook")
        self.assertIn("left", remaining.response)

    def test_hooks_override_cached_answers(self):
        self.db.cache_answer(
            "set a timer for 2 minutes", "stale cached answer", source="test"
        )
        result = self.engine.process_query("set a timer for 2 minutes")
        self.assertEqual(result.source, "hook")
        self.assertIn("Timer set", result.response)

    def test_daemon_timer_commands(self):
        from victoria_brain.client import DaemonClient
        from victoria_brain.config import AppConfig
        from victoria_brain.protocol import IPCMessage

        cfg = AppConfig()
        cfg.i18n.default_language = "en"
        client = DaemonClient(engine=self.engine, config=cfg)
        sent = []
        client._send_message = sent.append

        client._handle_message(
            IPCMessage("timer_command", {"action": "set", "seconds": 120})
        )
        pending = self.db.get_pending_alarms()
        self.assertEqual(len(pending), 1)
        self.assertEqual(pending[0]["label"], "2 minutes")
        self.assertEqual(sent[-1].msg_type, "timer_update")
        self.assertEqual(len(sent[-1].payload["timers"]), 1)

        client._handle_message(
            IPCMessage(
                "timer_command",
                {"action": "cancel", "id": pending[0]["id"]},
            )
        )
        self.assertEqual(self.db.get_pending_alarms(), [])
        self.assertEqual(sent[-1].payload["timers"], [])
        client.stop()

    def test_scheduler_fires_once(self):
        fired = threading.Event()
        received = []

        def on_due(alarm):
            received.append(alarm)
            fired.set()

        scheduler = AlarmScheduler(self.db, on_due, poll_interval=0.02)
        scheduler.start()
        try:
            self.db.add_alarm(label="short", trigger_at=time.time() + 0.05)
            self.assertTrue(fired.wait(2.0), "scheduler did not fire the alarm")
            self.assertEqual(received[0]["label"], "short")
            self.assertEqual(self.db.get_pending_alarms(), [])
        finally:
            scheduler.stop()

    def test_scheduler_skips_cancelled_alarms(self):
        fired = threading.Event()
        scheduler = AlarmScheduler(
            self.db, lambda alarm: fired.set(), poll_interval=0.02
        )
        alarm_id = self.db.add_alarm(label="cancelled", trigger_at=time.time() + 0.05)
        self.db.update_alarm_status(alarm_id, "cancelled")
        scheduler.start()
        try:
            self.assertFalse(fired.wait(0.3))
        finally:
            scheduler.stop()

    def test_status_and_potato_do_not_cancel_pending_timer(self):
        from victoria_brain.hooks.builtin import AlarmHook

        self.db.add_alarm(label="tea", trigger_at=time.time() + 120)
        hook = AlarmHook(db=self.db)
        hook.execute("check timer status", {})
        self.assertEqual(len(self.db.get_pending_alarms()), 1)
        hook.execute("set a potato timer for 5 minutes", {})
        self.assertGreaterEqual(len(self.db.get_pending_alarms()), 1)

    def test_reminder_phrase_sets_labeled_alarm(self):
        from victoria_brain.hooks.builtin import AlarmHook

        hook = AlarmHook(db=self.db)
        query = "remind me to buy clothes in two hours"
        self.assertTrue(hook.can_handle(query))
        res = hook.execute(query, {})
        self.assertTrue(res.handled)
        pending = self.db.get_pending_alarms()
        self.assertEqual(len(pending), 1)
        self.assertEqual(pending[0]["label"], "buy clothes")
        self.assertEqual(res.data["duration_s"], 7200)


if __name__ == "__main__":
    unittest.main()
