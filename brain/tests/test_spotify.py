#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import sys
import types
import unittest
from unittest.mock import MagicMock, patch

from victoria_brain.cli import build_engine
from victoria_brain.config import AppConfig, SpotifyConfig
from victoria_brain.db import AssistantDB
from victoria_brain.engine import AssistantEngine
from victoria_brain.llm import MultiProviderRouter, OllamaProvider
from victoria_brain.spotify import (
    SoloistClient,
    SpotifyHook,
    SpotifyIntentParser,
    UnconfiguredSpotifyClient,
)


class TestSpotifyIntegration(unittest.TestCase):
    def setUp(self):
        self.client = SoloistClient(
            ws_url="ws://127.0.0.1:9455",
            device_name="Victoria Speaker",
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

    def test_soloist_client_operations(self):
        self.assertTrue(self.client.is_configured)

        with patch.object(self.client, "_send_command") as mock_cmd:
            mock_cmd.return_value = {"type": "command_result", "command": "play"}
            self.assertTrue(self.client.play())
            self.assertTrue(self.client.pause())
            self.assertTrue(self.client.resume())
            self.assertTrue(self.client.next_track())
            self.assertTrue(self.client.previous_track())
            self.assertTrue(self.client.set_volume(80))
            mock_cmd.assert_any_call("set_volume", {"volume": 80})

            mock_cmd.return_value = {
                "type": "playback_state",
                "status": "playing",
                "volume": 55,
                "position": {"position_ms": 32000},
                "item": {
                    "uri": "spotify:track:123",
                    "decorations": {
                        "identity": {"name": "Lofi Chill Beats"},
                        "playback": {"duration_ms": 180000},
                    },
                },
            }
            state = self.client.get_playback_state()
            self.assertTrue(state.is_playing)
            self.assertEqual(state.current_track.title, "Lofi Chill Beats")
            self.assertEqual(state.current_track.id, "123")
            self.assertEqual(state.progress_ms, 32000)
            self.assertEqual(state.volume_percent, 55)
            self.assertEqual(state.device_name, "Victoria Speaker")

    def test_send_command_skips_initial_auth_state_for_get_state(self):
        fake_ws = MagicMock()
        fake_ws.recv.side_effect = [
            json.dumps({"type": "auth_state", "logged_in": True}),
            json.dumps({"type": "playback_state", "status": "playing"}),
        ]
        ctx = MagicMock()
        ctx.__enter__.return_value = fake_ws
        ctx.__exit__.return_value = False
        ws_mod = types.ModuleType("websockets")
        sync_mod = types.ModuleType("websockets.sync")
        client_mod = types.ModuleType("websockets.sync.client")
        client_mod.connect = MagicMock(return_value=ctx)
        with patch.dict(
            sys.modules,
            {
                "websockets": ws_mod,
                "websockets.sync": sync_mod,
                "websockets.sync.client": client_mod,
            },
        ):
            res = self.client._send_command("get_state")
        self.assertIsNotNone(res)
        self.assertEqual(res["type"], "playback_state")

    def test_engine_spotify_voice_flow(self):
        router = MultiProviderRouter([OllamaProvider()])
        engine = AssistantEngine(
            db=AssistantDB(":memory:"), router=router, spotify_client=self.client
        )

        with patch.object(
            self.client, "_send_command", return_value={"type": "command_result"}
        ):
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
        engine = AssistantEngine(
            db=AssistantDB(":memory:"), router=router, spotify_client=unconf_client
        )

        res_vi = engine.process_query("phát nhạc lofi")
        self.assertEqual(res_vi.source, "hook")
        self.assertIn("chưa được cấu hình", res_vi.response)

        res_en = engine.process_query("play some jazz music")
        self.assertEqual(res_en.source, "hook")
        self.assertIn("not configured", res_en.response)

    def test_malformed_playback_state_and_edge_cases(self):
        from victoria_brain.spotify import SpotifyHook, SpotifyIntentParser

        payload = {
            "type": "playback_state",
            "status": "playing",
            "volume": "invalid",
            "item": {
                "uri": 12345,
                "decorations": {
                    "identity": {"name": "Song"},
                    "creators": [{"entity": None}],
                    "parent": {"entity": None},
                },
            },
        }
        with patch.object(self.client, "_send_command", return_value=payload):
            state = self.client.get_playback_state()
            self.assertTrue(state.is_playing)
            self.assertEqual(state.volume_percent, 0)
            self.assertEqual(state.current_track.title, "Song")

        hook = SpotifyHook(client=self.client)
        with patch.object(
            self.client, "_send_command", return_value={"type": "command_result"}
        ) as mock_cmd:
            res = hook.execute("set volume to 0", {})
            self.assertEqual(mock_cmd.call_args_list[0].args[1], {"volume": 0})
            self.assertIn("0%", res.response)

        intent = SpotifyIntentParser().parse("  play   bohemian rhapsody")
        self.assertIsNotNone(intent)
        self.assertEqual(intent.query, "bohemian rhapsody")

        intent_open = SpotifyIntentParser().parse(
            "open Blinding Lights on spotify by The Weeknd"
        )
        self.assertIsNotNone(intent_open)
        self.assertEqual(intent_open.action, "play")
        self.assertEqual(intent_open.query, "Blinding Lights The Weeknd")

        intent_and_play = SpotifyIntentParser().parse(
            "open spotify and play Blinding Lights"
        )
        self.assertIsNotNone(intent_and_play)
        self.assertEqual(intent_and_play.action, "play")
        self.assertEqual(intent_and_play.query, "Blinding Lights")

        intent_resume = SpotifyIntentParser().parse("open spotify")
        self.assertIsNotNone(intent_resume)
        self.assertEqual(intent_resume.action, "resume")

    def test_cli_spotify_config_resolution(self):
        cfg_real = AppConfig(
            spotify=SpotifyConfig(
                soloist_api_key="spak_test",
            )
        )
        eng_real = build_engine(":memory:", cfg_real)
        self.assertIsInstance(eng_real.spotify_client, SoloistClient)

        cfg_unconf = AppConfig(
            spotify=SpotifyConfig(
                soloist_api_key="",
            )
        )
        eng_unconf = build_engine(":memory:", cfg_unconf)
        self.assertIsInstance(eng_unconf.spotify_client, UnconfiguredSpotifyClient)

    def test_soloist_falls_back_to_web_client_when_inactive(self):
        from victoria_brain.spotify.models import PlaybackState, Track

        web = MagicMock()
        web.is_configured = True
        web.access_token = "tok_web"
        web.get_playback_state.return_value = PlaybackState(
            is_configured=True,
            is_playing=True,
            current_track=Track(id="pc1", title="PC Song", artist="PC Artist"),
            progress_ms=45000,
            device_name="My PC",
            device_id="dev_pc",
            access_token="tok_web",
        )
        client = SoloistClient(ws_url="ws://127.0.0.1:9455", web_client=web)
        inactive_payload = {
            "type": "playback_state",
            "is_active": False,
            "status": "paused",
            "item": {
                "uri": "spotify:track:stale1",
                "decorations": {"identity": {"name": "Stale Pi Song"}},
            },
        }
        with patch.object(client, "_send_command", return_value=inactive_payload):
            state = client.get_playback_state()
        self.assertEqual(state.current_track.title, "PC Song")
        self.assertEqual(state.device_name, "My PC")
        self.assertEqual(state.progress_ms, 45000)

    def test_soloist_preserves_progress_when_position_omitted(self):
        first_payload = {
            "type": "playback_state",
            "is_active": True,
            "status": "playing",
            "position": {"position_ms": 62000},
            "item": {
                "uri": "spotify:track:abc",
                "decorations": {
                    "identity": {"name": "Active Song"},
                    "playback": {"duration_ms": 200000},
                },
            },
        }
        second_payload = {
            "type": "playback_state",
            "is_active": True,
            "status": "playing",
            "item": {
                "uri": "spotify:track:abc",
                "decorations": {
                    "identity": {"name": "Active Song"},
                    "playback": {"duration_ms": 200000},
                },
            },
        }
        with patch.object(
            self.client, "_send_command", side_effect=[first_payload, second_payload]
        ):
            s1 = self.client.get_playback_state()
            s2 = self.client.get_playback_state()
        self.assertEqual(s1.progress_ms, 62000)
        self.assertGreaterEqual(s2.progress_ms, 62000)

    def test_soloist_play_query_fails_cleanly_without_web_client(self):
        from victoria_brain.spotify import SpotifyHook

        with patch.object(self.client, "_send_command", return_value=None):
            self.assertFalse(self.client.play("Sunset Blvd"))

        hook = SpotifyHook(client=self.client)
        with patch.object(self.client, "_send_command", return_value=None):
            res = hook.execute("play Sunset Blvd", {"language": "en"})
        self.assertTrue(res.handled)
        self.assertFalse(res.data["success"])
        self.assertIn("could not", res.response.lower())

    def test_soloist_falls_back_to_web_client_when_unauthenticated(self):
        web = MagicMock()
        web.is_configured = True
        web.search_track_uri.return_value = "spotify:track:999"
        web.play.return_value = True
        web.pause.return_value = True
        client = SoloistClient(ws_url="ws://127.0.0.1:9455", web_client=web)
        with patch.object(client, "_send_command", return_value=None):
            self.assertTrue(client.play("Sunset Blvd"))
            self.assertTrue(client.pause())
        web.play.assert_called_once_with("Sunset Blvd")
        web.pause.assert_called_once()

    def test_parser_avoids_substring_false_positives(self):
        from victoria_brain.spotify import SpotifyIntentParser

        parser = SpotifyIntentParser()
        self.assertIsNone(parser.parse("who is the best basketball player"))
        self.assertIsNone(parser.parse("ask the skipper about the boat"))

    def test_web_client_play_returns_false_when_query_not_found(self):
        from victoria_brain.spotify import SpotifyWebClient

        web = SpotifyWebClient(
            client_id="cid", client_secret="csec", refresh_token="rt"
        )
        with (
            patch.object(web, "search_track_uri", return_value=None),
            patch.object(web, "_request") as req,
        ):
            self.assertFalse(web.play("nonexistent song xyz"))
            req.assert_not_called()

    def test_web_client_search_track_uri_populates_last_searched_track(self):
        from victoria_brain.spotify import SpotifyWebClient

        web = SpotifyWebClient(
            client_id="cid", client_secret="csec", refresh_token="rt"
        )
        payload = {
            "tracks": {
                "items": [
                    {
                        "id": "trk123",
                        "name": "Fame is a Gun",
                        "uri": "spotify:track:trk123",
                        "duration_ms": 195000,
                        "artists": [{"name": "Addison Rae"}],
                        "album": {"name": "Addison"},
                    }
                ]
            }
        }
        with patch.object(web, "_request", return_value=payload):
            uri = web.search_track_uri("Fame is a Gun Addison Rae")
        self.assertEqual(uri, "spotify:track:trk123")
        self.assertIsNotNone(web.last_searched_track)
        self.assertEqual(web.last_searched_track.id, "trk123")
        self.assertEqual(web.last_searched_track.title, "Fame is a Gun")
        self.assertEqual(web.last_searched_track.artist, "Addison Rae")


if __name__ == "__main__":
    unittest.main()
