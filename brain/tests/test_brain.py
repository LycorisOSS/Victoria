#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import os
import tempfile
import unittest

from daqiao_brain.db import AssistantDB, normalize_query
from daqiao_brain.engine import AssistantEngine
from daqiao_brain.hooks import HookRegistry, TimeHook
from daqiao_brain.llm import MockLocalProvider, MultiProviderRouter
from daqiao_brain.protocol import IPCMessage


class TestDaqiaoBrain(unittest.TestCase):
    def setUp(self):
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.db_path = os.path.join(self.tmp_dir.name, "test.db")
        self.db = AssistantDB(self.db_path)

    def tearDown(self):
        self.tmp_dir.cleanup()

    def test_query_normalization(self):
        self.assertEqual(normalize_query("What time is it?"), "what time is it")
        self.assertEqual(normalize_query("   Hello,   World!  "), "hello world")

    def test_db_caching(self):
        self.assertIsNone(self.db.get_cached_answer("what is your name"))
        self.db.cache_answer("what is your name", "My name is Daqiao", source="test")
        hit = self.db.get_cached_answer("what is your name?")
        self.assertIsNotNone(hit)
        self.assertEqual(hit.answer, "My name is Daqiao")
        self.assertEqual(hit.hit_count, 1)

    def test_engine_fast_path_and_caching(self):
        router = MultiProviderRouter([MockLocalProvider()])
        engine = AssistantEngine(db=self.db, router=router)

        # Hook hit
        res_hook = engine.process_query("what is the time")
        self.assertEqual(res_hook.source, "hook")
        self.assertIn("The current time is", res_hook.response)

        # LLM fallback
        res_llm = engine.process_query("tell me a random riddle")
        self.assertTrue(res_llm.source.startswith("llm:"))
        self.assertIn("[Offline Assistant]", res_llm.response)

        # Cache hit on second invocation
        res_cache = engine.process_query("tell me a random riddle")
        self.assertTrue(res_cache.source.startswith("cache:"))
        self.assertEqual(res_cache.response, res_llm.response)

    def test_protocol_framing(self):
        msg = IPCMessage("test_event", {"payload_key": 123})
        line = msg.to_line()
        self.assertTrue(line.endswith(b"\n"))
        parsed = IPCMessage.from_line(line)
        self.assertIsNotNone(parsed)
        self.assertEqual(parsed.msg_type, "test_event")
        self.assertEqual(parsed.payload.get("payload_key"), 123)


if __name__ == "__main__":
    unittest.main()
