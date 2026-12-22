#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock

from victoria_brain.hooks.usb_media import UsbMediaHook, UsbMediaPlayer


class TestUsbMedia(unittest.TestCase):
    def test_list_and_find_tracks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "jazz.mp3").write_bytes(b"mp3")
            (root / "readme.txt").write_text("ignored", encoding="utf-8")

            player = UsbMediaPlayer(usb_root=root)
            tracks = player.list_tracks()
            self.assertEqual([t.name for t in tracks], ["jazz.mp3"])
            self.assertEqual(player.find_track("play jazz"), root / "jazz.mp3")

    def test_hook_restricted_actions(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            track = root / "lofi.mp3"
            track.write_bytes(b"mp3")

            player = UsbMediaPlayer(usb_root=root)
            player.play = MagicMock(return_value=True)
            player.stop = MagicMock(return_value=True)

            hook = UsbMediaHook(player=player)
            self.assertTrue(hook.can_handle("play lofi from usb"))
            self.assertFalse(hook.can_handle("delete all files on usb"))

            res = hook.execute("play lofi from usb", {})
            self.assertTrue(res.handled)
            self.assertIn("lofi.mp3", res.response)
            player.play.assert_called_once_with(track)

            list_res = hook.execute("list music on usb", {})
            self.assertTrue(list_res.handled)
            self.assertIn("lofi.mp3", list_res.response)

    def test_play_stop_track_and_next_track_skip(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bad = root / "a_bad.mp3"
            good = root / "stop.mp3"
            bad.write_bytes(b"mp3")
            good.write_bytes(b"mp3")

            player = UsbMediaPlayer(usb_root=root)
            player.play = MagicMock(side_effect=lambda p: p == good)
            hook = UsbMediaHook(player=player)

            res_play = hook.execute("play stop", {})
            self.assertEqual(res_play.response, "Playing stop.mp3.")

            res_next = hook.execute("next usb track", {})
            self.assertEqual(res_next.response, "Playing stop.mp3.")
