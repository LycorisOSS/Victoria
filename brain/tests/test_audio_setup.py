#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

AUDIO_SETUP = Path(__file__).resolve().parents[2] / "scripts" / "audio_setup.sh"


class TestAudioSetup(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name) / "asound"
        self.root.mkdir()
        self.bin = Path(self.tmp.name) / "bin"
        self.bin.mkdir()
        self.config = Path(self.tmp.name) / "victoria.toml"
        self.conf = Path(self.tmp.name) / "asound.conf"
        self._write_stub("aplay", "RATE:  [44100 48000]", "CHANNELS:  [2 2]")
        self._write_stub("arecord", "RATE:  [16000]", "CHANNELS:  [1 1]")

    def tearDown(self):
        self.tmp.cleanup()

    def _write_stub(self, name, rate, channels):
        path = self.bin / name
        path.write_text(f'#!/usr/bin/env bash\necho "{rate}"\necho "{channels}"\n')
        path.chmod(0o755)

    def _write_cards(self, cards):
        lines = []
        for card, card_id, desc, playback, capture in cards:
            lines.append(f" {card} [{card_id:<16}]: {desc}")
            lines.append(f"                     {desc}")
            card_dir = self.root / f"card{card}"
            card_dir.mkdir()
            if playback:
                (card_dir / "pcm0p").mkdir()
            if capture:
                (card_dir / "pcm0c").mkdir()
        (self.root / "cards").write_text("\n".join(lines) + "\n")

    def _write_config(self, capture="auto", playback="auto"):
        self.config.write_text(
            f'[audio]\ncapture_device = "{capture}"\nplayback_device = "{playback}"\n'
        )

    def _run(self, *args):
        env = os.environ.copy()
        env["PATH"] = f"{self.bin}:{env['PATH']}"
        env["VICTORIA_ASOUND_ROOT"] = str(self.root)
        env["VICTORIA_ASOUND_CONF"] = str(self.conf)
        env["VICTORIA_CONFIG"] = str(self.config)
        result = subprocess.run(
            ["bash", str(AUDIO_SETUP), *args],
            env=env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return self.conf.read_text() if self.conf.exists() else ""

    def test_auto_prefers_full_duplex_usb(self):
        self._write_config()
        self._write_cards(
            [
                (0, "bcm2835_headpho", "bcm2835 - bcm2835 Headphones", True, False),
                (1, "Luna", "USB-Audio - eMeet Luna", True, True),
            ]
        )

        conf = self._run()

        self.assertEqual(conf.count('pcm "hw:1,0"'), 2)
        self.assertNotIn("hw:0,0", conf)
        self.assertIn('playback.pcm "victoria_playback"', conf)
        self.assertIn('capture.pcm "victoria_capture"', conf)

    def test_auto_splits_usb_mic_and_onboard_playback(self):
        self._write_config()
        self._write_cards(
            [
                (0, "bcm2835_headpho", "bcm2835 - bcm2835 Headphones", True, False),
                (1, "USB", "USB-Audio - USB Microphone", False, True),
            ]
        )

        conf = self._run()

        self.assertIn('pcm "hw:0,0"', conf)
        self.assertIn('pcm "hw:1,0"', conf)
        self.assertIn("rate 48000", conf)
        self.assertIn("rate 16000", conf)
        self.assertIn("channels 1", conf)
        self.assertIn('playback.pcm "victoria_playback"', conf)
        self.assertIn('capture.pcm "victoria_capture"', conf)

    def test_auto_ignores_hdmi_for_playback(self):
        self._write_config()
        self._write_cards(
            [
                (0, "bcm2835_headpho", "bcm2835 - bcm2835 Headphones", True, False),
                (1, "vc4hdmi0", "vc4-hdmi - vc4-hdmi-0", True, False),
                (2, "vc4hdmi1", "vc4-hdmi - vc4-hdmi-1", True, False),
            ]
        )

        conf = self._run()

        self.assertIn('pcm "hw:0,0"', conf)
        self.assertNotIn('pcm "hw:1,0"', conf)
        self.assertIn('playback.pcm "victoria_playback"', conf)

    def test_explicit_split_devices(self):
        self._write_config(capture="plughw:1,0", playback="plughw:0,0")
        self._write_cards(
            [
                (0, "bcm2835_headpho", "bcm2835 - bcm2835 Headphones", True, False),
                (1, "USB", "USB-Audio - USB Microphone", False, True),
            ]
        )

        conf = self._run()

        self.assertIn('pcm "hw:0,0"', conf)
        self.assertIn('pcm "hw:1,0"', conf)

    def test_explicit_card_names(self):
        self._write_config(capture="plughw:USB,0", playback="plughw:bcm2835_headpho,0")
        self._write_cards(
            [
                (0, "bcm2835_headpho", "bcm2835 - bcm2835 Headphones", True, False),
                (1, "USB", "USB-Audio - USB Microphone", False, True),
            ]
        )

        conf = self._run()

        self.assertIn('pcm "hw:0,0"', conf)
        self.assertIn('pcm "hw:1,0"', conf)

    def test_capture_none_keeps_playback(self):
        self._write_config(capture="none")
        self._write_cards(
            [
                (0, "bcm2835_headpho", "bcm2835 - bcm2835 Headphones", True, False),
                (1, "Luna", "USB-Audio - eMeet Luna", True, True),
            ]
        )

        conf = self._run()

        self.assertNotIn("victoria_capture", conf)
        self.assertIn('playback.pcm "victoria_playback"', conf)

    def test_hotplug_removes_generated_profile_without_cards(self):
        self._write_config()
        (self.root / "cards").write_text("")
        self.conf.write_text("# Generated by victoria-audio-setup.\n")

        conf = self._run("--hotplug")

        self.assertEqual(conf, "")

    def test_boot_keeps_profile_without_cards(self):
        self._write_config()
        (self.root / "cards").write_text("")
        self.conf.write_text("# Generated by victoria-audio-setup.\n")

        conf = self._run()

        self.assertIn("Generated by victoria-audio-setup", conf)

    def test_continuous_range_prefers_48khz_and_2ch_and_arecord_uses_duration(self):
        args_log = Path(self.tmp.name) / "arecord_args.txt"
        arecord_stub = self.bin / "arecord"
        arecord_stub.write_text(
            f'#!/usr/bin/env bash\necho "$*" > "{args_log}"\n'
            'echo "RATE: [8000 96000]"\necho "CHANNELS: [1 6]"\n'
        )
        arecord_stub.chmod(0o755)
        self._write_stub("aplay", "RATE: [8000 96000]", "CHANNELS: [1 6]")
        self._write_config()
        self._write_cards(
            [
                (1, "Luna", "USB-Audio - eMeet Luna", True, True),
            ]
        )

        conf = self._run()

        self.assertIn("rate 48000", conf)
        self.assertIn("channels 2", conf)
        self.assertIn("-d 1", args_log.read_text())


if __name__ == "__main__":
    unittest.main()
