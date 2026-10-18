#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest

from daqiao_brain.engine import AssistantEngine
from daqiao_brain.llm import MockLocalProvider, MultiProviderRouter
from daqiao_brain.spotify import (
    MockSpotifyClient,
    SpotifyHook,
    SpotifyIntentParser,
    UnconfiguredSpotifyClient,
)


class TestSpotifyIntegration(unittest.TestCase):
    def setUp(self):
        self.client = MockSpotifyClient()
        self.parser = SpotifyIntentParser()
        self.hook = SpotifyHook(client=self.client)

    def test_parser_english(self):
        i_play = self.parser.parse("play jazz music")
        self.assertIsNotNone(i_play)
        self.assertEqual(i_play.action, "play")
        self.assertEqual(i_play.query, "jazz music")

        i_pause = self.parser.parse("pause music please")
        self.assertIsNotNone(i_pause)
        self.assertEqual(i_pause.action, "pause")

        i_resume = self.parser.parse("resume music")
        self.assertIsNotNone(i_resume)
        self.assertEqual(i_resume.action, "resume")

        i_next = self.parser.parse("skip to next song")
        self.assertIsNotNone(i_next)
        self.assertEqual(i_next.action, "next")

        i_prev = self.parser.parse("play previous track")
        self.assertIsNotNone(i_prev)
        self.assertEqual(i_prev.action, "previous")

        i_query = self.parser.parse("what song is playing right now")
        self.assertIsNotNone(i_query)
        self.assertEqual(i_query.action, "query")

        i_vol = self.parser.parse("set volume to 80")
        self.assertIsNotNone(i_vol)
        self.assertEqual(i_vol.action, "volume")
        self.assertEqual(i_vol.target_value, 80)

    def test_parser_vietnamese_accented_and_unaccented(self):
        # Accented
        i_play_vi = self.parser.parse("phát bài hát lofi")
        self.assertIsNotNone(i_play_vi)
        self.assertEqual(i_play_vi.action, "play")

        i_pause_vi = self.parser.parse("tạm dừng nhạc")
        self.assertIsNotNone(i_pause_vi)
        self.assertEqual(i_pause_vi.action, "pause")

        i_next_vi = self.parser.parse("chuyển bài tiếp theo")
        self.assertIsNotNone(i_next_vi)
        self.assertEqual(i_next_vi.action, "next")

        i_query_vi = self.parser.parse("đang phát bài gì")
        self.assertIsNotNone(i_query_vi)
        self.assertEqual(i_query_vi.action, "query")

        # Unaccented
        i_play_unacc = self.parser.parse("bat nhac")
        self.assertIsNotNone(i_play_unacc)
        self.assertEqual(i_play_unacc.action, "play")

        i_skip_unacc = self.parser.parse("chuyen bai")
        self.assertIsNotNone(i_skip_unacc)
        self.assertEqual(i_skip_unacc.action, "next")

        i_vol_unacc = self.parser.parse("chinh am luong 90")
        self.assertIsNotNone(i_vol_unacc)
        self.assertEqual(i_vol_unacc.action, "volume")
        self.assertEqual(i_vol_unacc.target_value, 90)

    def test_client_operations(self):
        self.client.play("Lofi")
        state = self.client.get_playback_state()
        self.assertTrue(state.is_playing)
        self.assertEqual(state.current_track.title, "Lofi Study Session")

        self.client.pause()
        self.assertFalse(self.client.get_playback_state().is_playing)

        self.client.resume()
        self.assertTrue(self.client.get_playback_state().is_playing)

        self.client.next_track()
        self.assertEqual(
            self.client.get_playback_state().current_track.title, "Nang Tho"
        )

        self.client.set_volume(50)
        self.assertEqual(self.client.get_playback_state().volume_percent, 50)

    def test_engine_spotify_voice_flow(self):
        router = MultiProviderRouter([MockLocalProvider()])
        engine = AssistantEngine(router=router, spotify_client=self.client)

        res_play = engine.process_query("phát nhạc")
        self.assertEqual(res_play.source, "hook")
        self.assertIn("Spotify", res_play.response)
        self.assertTrue(self.client.get_playback_state().is_playing)

        res_pause = engine.process_query("tạm dừng")
        self.assertEqual(res_pause.source, "hook")
        self.assertFalse(self.client.get_playback_state().is_playing)

        res_next_en = engine.process_query("next song")
        self.assertEqual(res_next_en.source, "hook")
        self.assertIn("Skipped", res_next_en.response)

    def test_unconfigured_spotify_flow(self):
        unconf_client = UnconfiguredSpotifyClient()
        self.assertFalse(unconf_client.is_configured)
        self.assertFalse(unconf_client.play("jazz"))
        self.assertFalse(unconf_client.get_playback_state().is_configured)

        router = MultiProviderRouter([MockLocalProvider()])
        engine = AssistantEngine(router=router, spotify_client=unconf_client)

        res_vi = engine.process_query("phát nhạc lofi")
        self.assertEqual(res_vi.source, "hook")
        self.assertIn("chưa được cấu hình", res_vi.response)

        res_en = engine.process_query("play some jazz music")
        self.assertEqual(res_en.source, "hook")
        self.assertIn("not configured", res_en.response)

    def test_dynamic_song_resolution(self):
        # Asking for an arbitrary song not in any preloaded playlist
        self.client.play("Shape of You by Ed Sheeran")
        state = self.client.get_playback_state()
        self.assertTrue(state.is_playing)
        self.assertEqual(state.current_track.title, "Shape Of You")
        self.assertEqual(state.current_track.artist, "Ed Sheeran")

        self.client.play("Cắt Đôi Nỗi Sầu cua Tăng Duy Tân")
        state2 = self.client.get_playback_state()
        self.assertEqual(state2.current_track.title, "Cắt Đôi Nỗi Sầu")
        self.assertEqual(state2.current_track.artist, "Tăng Duy Tân")


if __name__ == "__main__":
    unittest.main()
