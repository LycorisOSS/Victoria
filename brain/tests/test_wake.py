#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest

from daqiao_brain.wake import WakePhraseMatcher, WakeWordListener, WakeWordUnavailable


class TestWakePhraseMatcher(unittest.TestCase):
    def test_extracts_default_phrase(self):
        matcher = WakePhraseMatcher("hey daqiao")
        self.assertTrue(matcher.is_configured)
        self.assertEqual(
            matcher.extract("hey daqiao turn on the lights"),
            "turn on the lights",
        )
        self.assertEqual(
            matcher.extract("Hey, Daqiao, what time is it?"),
            "what time is it",
        )
        self.assertEqual(
            matcher.extract("daqiao what's the weather"), "whats the weather"
        )
        self.assertEqual(matcher.extract("hey daqiao"), "")

    def test_accepts_greeting_variants(self):
        matcher = WakePhraseMatcher("hey daqiao")
        self.assertEqual(matcher.extract("okay daqiao set a timer"), "set a timer")
        self.assertEqual(matcher.extract("chào daqiao bật đèn"), "bật đèn")
        self.assertEqual(matcher.extract("alo daqiao"), "")
        self.assertEqual(matcher.extract("hey da qiao turn it up"), "turn it up")

    def test_rejects_other_speech(self):
        matcher = WakePhraseMatcher("hey daqiao")
        self.assertIsNone(matcher.extract("turn on the lights"))
        self.assertIsNone(matcher.extract(""))

    def test_custom_phrase(self):
        matcher = WakePhraseMatcher("hey computer")
        self.assertEqual(matcher.extract("hey computer play music"), "play music")
        self.assertEqual(matcher.extract("computer play music"), "play music")
        self.assertIsNone(matcher.extract("hey daqiao play music"))

    def test_empty_phrase_is_not_configured(self):
        matcher = WakePhraseMatcher("")
        self.assertFalse(matcher.is_configured)
        self.assertIsNone(matcher.extract("anything"))

    def test_missing_model_raises(self):
        with self.assertRaises(WakeWordUnavailable):
            WakeWordListener("/nonexistent/hey_daqiao.onnx")


if __name__ == "__main__":
    unittest.main()
