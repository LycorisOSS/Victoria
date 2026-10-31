#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest
from unittest.mock import MagicMock, patch

from daqiao_brain.cli import build_engine
from daqiao_brain.config import AppConfig, SpotifyConfig
from daqiao_brain.engine import AssistantEngine
from daqiao_brain.llm import MultiProviderRouter, OllamaProvider
from daqiao_brain.spotify import (
    SpotifyHook,
    SpotifyIntentParser,
    SpotifyWebClient,
    UnconfiguredSpotifyClient,
)


class TestSpotifyIntegration(unittest.TestCase):
    def setUp(self):
        self.client = SpotifyWebClient(
            access_token="test_token",
            device_name="Daqiao Speaker",
        )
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

    def test_spotify_web_client_operations(self):
        self.assertTrue(self.client.is_configured)

        with patch.object(self.client, "_request") as mock_req:
            # 1. Device resolution
            mock_req.return_value = {
                "devices": [
                    {"id": "dev_speaker", "name": "Daqiao Speaker", "is_active": True}
                ]
            }
            dev_id = self.client.get_device_id()
            self.assertEqual(dev_id, "dev_speaker")

            # 2. Play
            mock_req.return_value = {}
            ok_play = self.client.play()
            self.assertTrue(ok_play)
            mock_req.assert_called_with(
                "/me/player/play?device_id=dev_speaker", method="PUT", data={}
            )

            # 3. Pause
            ok_pause = self.client.pause()
            self.assertTrue(ok_pause)
            mock_req.assert_called_with(
                "/me/player/pause?device_id=dev_speaker", method="PUT"
            )

            # 4. Resume
            ok_resume = self.client.resume()
            self.assertTrue(ok_resume)

            # 5. Next
            ok_next = self.client.next_track()
            self.assertTrue(ok_next)

            # 6. Previous
            ok_prev = self.client.previous_track()
            self.assertTrue(ok_prev)

            # 7. Volume
            ok_vol = self.client.set_volume(80)
            self.assertTrue(ok_vol)

            # 8. Get Playback State
            mock_req.return_value = {
                "is_playing": True,
                "progress_ms": 32000,
                "item": {
                    "id": "trk_123",
                    "name": "Lofi Chill Beats",
                    "artists": [{"name": "Daqiao Artist"}],
                    "album": {
                        "name": "Lofi Study",
                        "images": [{"url": "https://example.com/art.jpg"}],
                    },
                    "duration_ms": 180000,
                    "uri": "spotify:track:123",
                },
            }
            state = self.client.get_playback_state()
            self.assertTrue(state.is_playing)
            self.assertEqual(state.current_track.title, "Lofi Chill Beats")
            self.assertEqual(state.current_track.artist, "Daqiao Artist")

    def test_spotify_web_client_refresh_token(self):
        client = SpotifyWebClient(
            client_id="test_id",
            client_secret="test_sec",
            refresh_token="sample_refresh_token",
        )
        self.assertTrue(client.is_configured)

        with patch("urllib.request.urlopen") as mock_urlopen:
            mock_resp = MagicMock()
            mock_resp.status = 200
            mock_resp.read.return_value = b'{"access_token": "refreshed_bearer_token"}'
            mock_resp.__enter__.return_value = mock_resp
            mock_urlopen.return_value = mock_resp

            ok = client._ensure_access_token()
            self.assertTrue(ok)
            self.assertEqual(client.access_token, "refreshed_bearer_token")

    def test_engine_spotify_voice_flow(self):
        router = MultiProviderRouter([OllamaProvider()])
        engine = AssistantEngine(router=router, spotify_client=self.client)

        with patch.object(self.client, "_request", return_value={}):
            res_play = engine.process_query("phát nhạc")
            self.assertEqual(res_play.source, "hook")
            self.assertIn("Spotify", res_play.response)

            res_pause = engine.process_query("tạm dừng")
            self.assertEqual(res_pause.source, "hook")

            res_next_en = engine.process_query("next song")
            self.assertEqual(res_next_en.source, "hook")
            self.assertIn("Skipped", res_next_en.response)

    def test_unconfigured_spotify_flow(self):
        unconf_client = UnconfiguredSpotifyClient()
        self.assertFalse(unconf_client.is_configured)
        self.assertFalse(unconf_client.play("jazz"))
        self.assertFalse(unconf_client.get_playback_state().is_configured)

        router = MultiProviderRouter([OllamaProvider()])
        engine = AssistantEngine(router=router, spotify_client=unconf_client)

        res_vi = engine.process_query("phát nhạc lofi")
        self.assertEqual(res_vi.source, "hook")
        self.assertIn("chưa được cấu hình", res_vi.response)

        res_en = engine.process_query("play some jazz music")
        self.assertEqual(res_en.source, "hook")
        self.assertIn("not configured", res_en.response)

    def test_cli_spotify_config_resolution(self):
        # Config with refresh token -> SpotifyWebClient
        cfg_real = AppConfig(
            spotify=SpotifyConfig(
                client_id="cid",
                client_secret="csec",
                refresh_token="rtoken",
            )
        )
        eng_real = build_engine("daqiao.db", cfg_real)
        self.assertIsInstance(eng_real.spotify_client, SpotifyWebClient)

        # Config without credentials -> UnconfiguredSpotifyClient
        cfg_unconf = AppConfig(
            spotify=SpotifyConfig(
                client_id="",
                client_secret="",
            )
        )
        eng_unconf = build_engine("daqiao.db", cfg_unconf)
        self.assertIsInstance(eng_unconf.spotify_client, UnconfiguredSpotifyClient)


if __name__ == "__main__":
    unittest.main()
