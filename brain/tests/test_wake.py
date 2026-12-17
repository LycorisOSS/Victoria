#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest

from daqiao_brain.wake import (
    WakePhraseMatcher,
    WakeWordListener,
    WakeWordUnavailable,
    enrollment_prompts_for,
)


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
            matcher.extract("daqiao what's the weather"), "what's the weather"
        )
        self.assertEqual(matcher.extract("hey daqiao"), "")

    def test_accepts_greeting_and_phonetic_variants(self):
        matcher = WakePhraseMatcher("hey daqiao")
        self.assertEqual(matcher.extract("okay daqiao set a timer"), "set a timer")
        self.assertEqual(matcher.extract("chào daqiao bật đèn"), "bật đèn")
        self.assertEqual(matcher.extract("alo daqiao"), "")
        self.assertEqual(matcher.extract("hey da qiao turn it up"), "turn it up")
        self.assertEqual(matcher.extract("hey da chao bật đèn"), "bật đèn")
        self.assertEqual(matcher.extract("hey da kiao play music"), "play music")

    def test_rejects_other_speech(self):
        matcher = WakePhraseMatcher("hey daqiao")
        self.assertIsNone(matcher.extract("turn on the lights"))
        self.assertIsNone(matcher.extract(""))

    def test_custom_phrase_and_enrollment_learning(self):
        matcher = WakePhraseMatcher("hey luna")
        self.assertEqual(matcher.extract("hey luna play music"), "play music")
        self.assertEqual(matcher.extract("luna play music"), "play music")
        self.assertIsNone(matcher.extract("hey daqiao play music"))

        prompts = enrollment_prompts_for("hey luna")
        self.assertEqual(len(prompts), 3)
        self.assertEqual(prompts[0], ("Hey Luna", ""))
        self.assertEqual(prompts[1], ("Hey Luna", ""))
        self.assertEqual(prompts[2][1], "remind me to buy clothes in 2 hours")

        # Simulate Whisper hearing "hey loona" during guided enrollment.
        learned = matcher.learn_alias_from_sample(
            "Hey Loona, remind me to buy clothes in 2 hours",
            expected_suffix=prompts[2][1],
        )
        self.assertEqual(learned, "hey loona")
        self.assertEqual(
            matcher.extract("Hey Loona, turn on the light"), "turn on the light"
        )

    def test_empty_phrase_is_not_configured(self):
        matcher = WakePhraseMatcher("")
        self.assertFalse(matcher.is_configured)
        self.assertIsNone(matcher.extract("anything"))

    def test_missing_model_raises(self):
        with self.assertRaises(WakeWordUnavailable):
            WakeWordListener("/nonexistent/hey_daqiao.onnx")

    def test_resolve_wake_model_presets_and_custom_fallback(self):
        import os
        import tempfile

        from daqiao_brain.wake import resolve_wake_model

        with tempfile.TemporaryDirectory() as td:
            alexa_path = os.path.join(td, "alexa_v0.1.onnx")
            daqiao_path = os.path.join(td, "hey_daqiao.onnx")
            open(alexa_path, "wb").close()
            open(daqiao_path, "wb").close()

            self.assertEqual(
                resolve_wake_model("Hey Alexa", search_dirs=[td]),
                os.path.abspath(alexa_path),
            )
            self.assertEqual(
                resolve_wake_model("Hey Daqiao", search_dirs=[td]),
                os.path.abspath(daqiao_path),
            )
            self.assertEqual(
                resolve_wake_model("custom", explicit_model_path=daqiao_path),
                os.path.abspath(daqiao_path),
            )
            self.assertIsNone(resolve_wake_model("Hey Buddy", search_dirs=[td]))


if __name__ == "__main__":
    unittest.main()
