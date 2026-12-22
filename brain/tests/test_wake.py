#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest

from victoria_brain.wake import (
    WakePhraseMatcher,
    WakeWordListener,
    WakeWordUnavailable,
    enrollment_prompts_for,
)


class TestWakePhraseMatcher(unittest.TestCase):
    def test_extracts_default_phrase(self):
        matcher = WakePhraseMatcher("hey victoria")
        self.assertTrue(matcher.is_configured)
        self.assertEqual(
            matcher.extract("hey victoria turn on the lights"),
            "turn on the lights",
        )
        self.assertEqual(
            matcher.extract("Hey, Victoria, what time is it?"),
            "what time is it",
        )
        self.assertEqual(
            matcher.extract("victoria what's the weather"), "what's the weather"
        )
        self.assertEqual(matcher.extract("hey victoria"), "")

    def test_accepts_greeting_and_phonetic_variants(self):
        matcher = WakePhraseMatcher("hey victoria")
        self.assertEqual(matcher.extract("okay victoria set a timer"), "set a timer")
        self.assertEqual(matcher.extract("chào victoria bật đèn"), "bật đèn")
        self.assertEqual(matcher.extract("alo victoria"), "")
        self.assertEqual(matcher.extract("hey vic toria turn it up"), "turn it up")
        self.assertEqual(matcher.extract("hey viktoria bật đèn"), "bật đèn")
        self.assertEqual(matcher.extract("hey bictoria play music"), "play music")

    def test_rejects_other_speech(self):
        matcher = WakePhraseMatcher("hey victoria")
        self.assertIsNone(matcher.extract("turn on the lights"))
        self.assertIsNone(matcher.extract(""))

    def test_custom_phrase_and_enrollment_learning(self):
        matcher = WakePhraseMatcher("hey luna")
        self.assertEqual(matcher.extract("hey luna play music"), "play music")
        self.assertEqual(matcher.extract("luna play music"), "play music")
        self.assertIsNone(matcher.extract("hey victoria play music"))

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
            WakeWordListener("/nonexistent/hey_victoria.onnx")

    def test_resolve_wake_model_presets_and_custom_fallback(self):
        import os
        import tempfile

        from victoria_brain.wake import resolve_wake_model

        with tempfile.TemporaryDirectory() as td:
            alexa_path = os.path.join(td, "alexa_v0.1.onnx")
            victoria_path = os.path.join(td, "hey_victoria.onnx")
            open(alexa_path, "wb").close()
            open(victoria_path, "wb").close()

            self.assertEqual(
                resolve_wake_model("Hey Alexa", search_dirs=[td]),
                os.path.abspath(alexa_path),
            )
            self.assertEqual(
                resolve_wake_model("Hey Victoria", search_dirs=[td]),
                os.path.abspath(victoria_path),
            )
            self.assertEqual(
                resolve_wake_model("custom", explicit_model_path=victoria_path),
                os.path.abspath(victoria_path),
            )
            self.assertIsNone(resolve_wake_model("Hey Buddy", search_dirs=[td]))

    def test_bundled_common_wake_models_resolve(self):
        import os

        from victoria_brain.wake import resolve_wake_model

        for phrase, expected_name in (
            ("Hey Victoria", "hey_victoria.onnx"),
            ("Victoria", "hey_victoria.onnx"),
            ("Hey Luna", "hey_luna.onnx"),
            ("Luna", "hey_luna.onnx"),
            ("Hey Nova", "hey_nova.onnx"),
            ("Nova", "hey_nova.onnx"),
            ("Hey Aria", "hey_aria.onnx"),
            ("Aria", "hey_aria.onnx"),
            ("Hey Friday", "hey_friday.onnx"),
            ("Friday", "hey_friday.onnx"),
            ("Hey Alice", "hey_alice.onnx"),
            ("Alice", "hey_alice.onnx"),
        ):
            resolved = resolve_wake_model(phrase)
            self.assertIsNotNone(resolved, f"expected bundled model for {phrase}")
            self.assertEqual(os.path.basename(resolved), expected_name)


if __name__ == "__main__":
    unittest.main()
