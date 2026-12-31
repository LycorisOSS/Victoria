#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import os
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

from victoria_brain.config import AppConfig
from victoria_brain.db import AssistantDB, normalize_query, strip_accents
from victoria_brain.engine import DEFAULT_SYSTEM_PROMPT, AssistantEngine
from victoria_brain.llm import (
    LLMResponse,
    MultiProviderRouter,
    OllamaProvider,
    OpenAICompatibleProvider,
)
from victoria_brain.protocol import IPCMessage


class TestVictoriaBrain(unittest.TestCase):
    def setUp(self):
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.db_path = os.path.join(self.tmp_dir.name, "test.db")
        self.db = AssistantDB(self.db_path)

    def tearDown(self):
        self.tmp_dir.cleanup()

    def test_query_normalization(self):
        self.assertEqual(normalize_query("What time is it?"), "what time is it")
        self.assertEqual(normalize_query("   Hello,   World!  "), "hello world")
        self.assertEqual(
            strip_accents("Đà Nẵng thời tiết tốt"), "Da Nang thoi tiet tot"
        )
        self.assertEqual(
            normalize_query("Đà Nẵng thời tiết tốt?", strip_diacritics=True),
            "da nang thoi tiet tot",
        )

    def test_db_caching(self):
        self.assertIsNone(self.db.get_cached_answer("what is your name"))
        self.db.cache_answer("what is your name", "My name is Victoria", source="test")
        hit = self.db.get_cached_answer("what is your name?")
        self.assertIsNotNone(hit)
        self.assertEqual(hit.answer, "My name is Victoria")
        self.assertEqual(hit.hit_count, 1)

    def test_db_fuzzy_and_accent_caching(self):
        self.db.cache_answer("what's the time", "It is 3 PM", source="test")

        # Exact match
        hit_exact = self.db.get_cached_answer("whats the time")
        self.assertIsNotNone(hit_exact)
        self.assertEqual(hit_exact.answer, "It is 3 PM")

        # Fuzzy match ("what is the time" vs "whats the time")
        hit_fuzzy = self.db.get_cached_answer("what is the time")
        self.assertIsNotNone(hit_fuzzy)
        self.assertEqual(hit_fuzzy.answer, "It is 3 PM")
        self.assertGreaterEqual(hit_fuzzy.hit_count, 2)

        # Non-matching query
        hit_none = self.db.get_cached_answer("tell me something completely different")
        self.assertIsNone(hit_none)

        # Accent-folded match
        self.db.cache_answer(
            "thời tiết hôm nay", "Hôm nay trời có mưa nhẹ", source="test"
        )
        hit_folded = self.db.get_cached_answer("thoi tiet hom nay")
        self.assertIsNotNone(hit_folded)
        self.assertEqual(hit_folded.answer, "Hôm nay trời có mưa nhẹ")

    def test_engine_fast_path_and_caching(self):
        provider = OpenAICompatibleProvider(api_key="test_key")
        with patch.object(provider, "generate") as mock_gen:
            mock_gen.return_value = LLMResponse(
                content="Here is a riddle: What gets wetter as it dries?",
                provider="openai",
                model="gpt-4o-mini",
                latency_ms=12.0,
            )
            router = MultiProviderRouter([provider])
            engine = AssistantEngine(db=self.db, router=router)

            # Hook hit
            res_hook = engine.process_query("what is the time")
            self.assertEqual(res_hook.source, "hook")
            self.assertIn("The current time is", res_hook.response)

            # LLM fallback
            res_llm = engine.process_query("tell me a random riddle")
            self.assertTrue(res_llm.source.startswith("llm:"))
            self.assertIn("What gets wetter", res_llm.response)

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

    def test_app_config_defaults_and_parsing(self):
        cfg = AppConfig()
        self.assertEqual(cfg.daemon.host, "127.0.0.1")
        self.assertEqual(cfg.daemon.port, 48123)
        self.assertEqual(cfg.audio.capture_device, "auto")
        self.assertEqual(cfg.audio.playback_device, "auto")
        self.assertIn("respeaker", cfg.audio.device_hints)
        self.assertIn("usb-audio", cfg.audio.device_hints)
        self.assertEqual(cfg.brain.db_path, "victoria.db")

        toml_data = {
            "daemon": {"port": 12345},
            "audio": {
                "capture_device": "hw:seeed2micvoicec",
                "energy_threshold": 1200.0,
                "device_hints": ["seeed", "custom_hat"],
            },
            "gui": {"dimensions": "800,480"},
        }
        custom_cfg = AppConfig.from_dict(toml_data)
        self.assertEqual(custom_cfg.daemon.port, 12345)
        self.assertEqual(custom_cfg.audio.capture_device, "hw:seeed2micvoicec")
        self.assertEqual(custom_cfg.audio.energy_threshold, 1200.0)
        self.assertEqual(custom_cfg.audio.device_hints, ["seeed", "custom_hat"])
        self.assertEqual(custom_cfg.gui.dimensions, "800,480")

    def test_config_round_trip_preserves_audio_settings(self):
        cfg = AppConfig()
        cfg.audio.pulse_interval = 120
        cfg.audio.preroll_frames = 7
        cfg.audio.min_speech_frames = 4
        cfg.audio.max_utterance_frames = 240
        cfg.audio.hysteresis_ratio = 0.75
        cfg.audio.preamble_ms = 450
        cfg.audio.adaptive_noise = False
        cfg.brain.system_prompt = 'Be brief, "please".'
        cfg.providers.ollama.max_tokens = 128

        path = Path(self.tmp_dir.name) / "roundtrip.toml"
        cfg.save(path)
        loaded = AppConfig.from_file(path)

        self.assertEqual(loaded.audio.pulse_interval, 120)
        self.assertEqual(loaded.audio.preroll_frames, 7)
        self.assertEqual(loaded.audio.min_speech_frames, 4)
        self.assertEqual(loaded.audio.max_utterance_frames, 240)
        self.assertEqual(loaded.audio.hysteresis_ratio, 0.75)
        self.assertEqual(loaded.audio.preamble_ms, 450)
        self.assertFalse(loaded.audio.adaptive_noise)
        self.assertEqual(loaded.brain.system_prompt, 'Be brief, "please".')
        self.assertEqual(loaded.providers.ollama.max_tokens, 128)
        self.assertEqual(loaded.providers.gemini.max_tokens, 0)

    def test_config_save_escapes_special_characters(self):
        cfg = AppConfig()
        cfg.user.name = 'Alex "The Builder"\\o/'
        cfg.wake.phrase = "hey victoria\nnext line"

        path = Path(self.tmp_dir.name) / "escaped.toml"
        cfg.save(path)
        loaded = AppConfig.from_file(path)

        self.assertEqual(loaded.user.name, 'Alex "The Builder"\\o/')
        self.assertEqual(loaded.wake.phrase, "hey victoria\nnext line")

    def test_engine_sends_default_system_prompt(self):
        provider = OpenAICompatibleProvider(api_key="test_key")
        captured = {}

        def fake_generate(messages, temperature=0.7):
            captured["messages"] = messages
            return LLMResponse(
                content="ok", provider="openai", model="gpt-4o-mini", latency_ms=1.0
            )

        with patch.object(provider, "generate", side_effect=fake_generate):
            engine = AssistantEngine(db=self.db, router=MultiProviderRouter([provider]))
            engine.process_query("tell me something")

        self.assertEqual(captured["messages"][0]["role"], "system")
        self.assertTrue(
            captured["messages"][0]["content"].startswith(DEFAULT_SYSTEM_PROMPT)
        )
        self.assertIn(
            "Current local date and time:", captured["messages"][0]["content"]
        )
        self.assertEqual(captured["messages"][-1]["role"], "user")

    def test_engine_uses_configured_system_prompt(self):
        provider = OpenAICompatibleProvider(api_key="test_key")
        captured = {}

        def fake_generate(messages, temperature=0.7):
            captured["messages"] = messages
            return LLMResponse(
                content="ok", provider="openai", model="gpt-4o-mini", latency_ms=1.0
            )

        with patch.object(provider, "generate", side_effect=fake_generate):
            engine = AssistantEngine(
                db=self.db,
                router=MultiProviderRouter([provider]),
                system_prompt="Answer in haiku only.",
            )
            engine.process_query("tell me something")

        self.assertTrue(
            captured["messages"][0]["content"].startswith("Answer in haiku only.")
        )
        self.assertIn(
            "Current local date and time:", captured["messages"][0]["content"]
        )

    def test_openai_provider_sends_max_tokens(self):
        provider = OpenAICompatibleProvider(api_key="test_key", max_tokens=64)
        response = {"choices": [{"message": {"content": "hi"}}]}
        with patch("victoria_brain.http_pool.post") as mock_post:
            mock_resp = MagicMock()
            mock_resp.read.return_value = json.dumps(response).encode("utf-8")
            mock_resp.__enter__.return_value = mock_resp
            mock_post.return_value = mock_resp

            provider.generate([{"role": "user", "content": "hi"}])

        payload = json.loads(mock_post.call_args.kwargs["data"].decode("utf-8"))
        self.assertEqual(payload["max_tokens"], 64)

    def test_query_failure_returns_error_response(self):
        from victoria_brain.client import DaemonClient

        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=AppConfig())
        sent = []
        client._send_message = sent.append

        with patch.object(engine, "process_query", side_effect=RuntimeError("down")):
            client._process_and_reply("hello")

        self.assertEqual(len(sent), 1)
        self.assertEqual(sent[0].msg_type, "assistant_response")
        self.assertEqual(sent[0].payload["source"], "error")
        self.assertTrue(sent[0].payload["response"])

    def test_settings_storage(self):
        self.assertIsNone(self.db.get_setting("user_name"))
        self.db.set_setting("user_name", "test_user")
        self.assertEqual(self.db.get_setting("user_name"), "test_user")
        self.db.set_setting("volume", "85")
        all_settings = self.db.get_all_settings()
        self.assertEqual(all_settings["user_name"], "test_user")
        self.assertEqual(all_settings["volume"], "85")

    def test_alarms_storage(self):
        now = 1000.0
        alarm_id = self.db.add_alarm(label="Tea timer", trigger_at=now + 300)
        self.assertGreater(alarm_id, 0)

        pending = self.db.get_pending_alarms()
        self.assertEqual(len(pending), 1)
        self.assertEqual(pending[0]["label"], "Tea timer")

        due = self.db.get_pending_alarms(due_before=now + 100)
        self.assertEqual(len(due), 0)

        due_later = self.db.get_pending_alarms(due_before=now + 500)
        self.assertEqual(len(due_later), 1)

        self.assertTrue(self.db.update_alarm_status(alarm_id, "fired"))
        self.assertEqual(len(self.db.get_pending_alarms()), 0)
        self.assertTrue(self.db.delete_alarm(alarm_id))

    def test_offline_knowledge(self):
        # Seeded responses
        ans = self.db.get_offline_knowledge("who made you")
        self.assertIsNotNone(ans)
        self.assertIn("LycorisOSS", ans)

        # Custom knowledge
        self.db.add_offline_knowledge(
            "where is the station", "The station is 500m north."
        )
        ans_custom = self.db.get_offline_knowledge("where is the station")
        self.assertEqual(ans_custom, "The station is 500m north.")

        # Accent-folded match (exact & substring)
        self.db.add_offline_knowledge("thời tiết", "Dự báo trời nắng đẹp.")
        self.assertEqual(
            self.db.get_offline_knowledge("thoi tiet"), "Dự báo trời nắng đẹp."
        )
        self.assertEqual(
            self.db.get_offline_knowledge("xem thoi tiet"), "Dự báo trời nắng đẹp."
        )

    def test_notes_storage(self):
        note_id = self.db.add_note("Buy organic milk")
        self.assertGreater(note_id, 0)

        active = self.db.get_active_notes()
        self.assertEqual(len(active), 1)
        self.assertEqual(active[0]["content"], "Buy organic milk")

        self.assertTrue(self.db.update_note_status(note_id, "completed"))
        self.assertEqual(len(self.db.get_active_notes()), 0)
        self.assertTrue(self.db.delete_note(note_id))

    def test_engine_new_hooks(self):
        router = MultiProviderRouter([OllamaProvider()])
        engine = AssistantEngine(db=self.db, router=router)

        # Offline knowledge hook
        res_identity = engine.process_query("who made you")
        self.assertEqual(res_identity.source, "hook")
        self.assertIn("LycorisOSS", res_identity.response)

        # Note hook
        res_note = engine.process_query("take a note call the doctor")
        self.assertEqual(res_note.source, "hook")
        self.assertIn("Note saved", res_note.response)
        notes = self.db.get_active_notes()
        self.assertEqual(len(notes), 1)
        self.assertIn("call the doctor", notes[0]["content"])

        # Alarm hook
        res_alarm = engine.process_query("set a timer for 5 minutes")
        self.assertEqual(res_alarm.source, "hook")
        self.assertIn("Timer set for 5 minutes", res_alarm.response)
        alarms = self.db.get_pending_alarms()
        self.assertEqual(len(alarms), 1)

        # User name hook
        res_who = engine.process_query("what is my name")
        self.assertEqual(res_who.source, "hook")
        self.assertIn("don't know your name yet", res_who.response)

        res_set_name = engine.process_query("my name is Alex")
        self.assertEqual(res_set_name.source, "hook")
        self.assertIn("Nice to meet you, Alex", res_set_name.response)
        self.assertEqual(self.db.get_setting("user_name"), "Alex")

        res_who_after = engine.process_query("what is my name")
        self.assertEqual(res_who_after.source, "hook")
        self.assertIn("Your name is Alex", res_who_after.response)

    def test_config_update_and_toml_serialization(self):
        cfg = AppConfig()
        cfg.apply_update(
            {
                "user_name": "custom_name",
                "language": "en",
                "llm_provider": "gemini",
                "gemini_api_key": "AIzaSyTestKey",
                "smarthome_provider": "homeassistant",
                "ha_url": "http://192.168.1.100:8123",
                "ha_token": "token123",
                "spotify_soloist_api_key": "spak_test",
            }
        )
        self.assertEqual(cfg.speech.language, "en")
        self.assertEqual(cfg.brain.default_provider, "gemini")
        self.assertEqual(cfg.providers.gemini.api_key, "AIzaSyTestKey")
        self.assertEqual(cfg.smarthome.provider, "homeassistant")
        self.assertEqual(cfg.smarthome.ha_url, "http://192.168.1.100:8123")
        self.assertEqual(cfg.smarthome.ha_token, "token123")
        self.assertEqual(cfg.spotify.soloist_api_key, "spak_test")
        self.assertEqual(cfg.user.name, "custom_name")
        self.assertIn('name = "custom_name"', cfg.to_toml())

        toml_str = cfg.to_toml()
        self.assertIn('api_key = "AIzaSyTestKey"', toml_str)
        self.assertIn('ha_url = "http://192.168.1.100:8123"', toml_str)
        self.assertIn('soloist_api_key = "spak_test"', toml_str)

    def test_auth_google_device_flow(self):
        from victoria_brain.auth import initiate_google_device_flow

        res = initiate_google_device_flow(client_id="")
        self.assertFalse(res["success"])
        self.assertIn("No Google Client ID", res["error"])

    def test_weather_config_round_trip(self):
        from victoria_brain.config import AppConfig

        cfg = AppConfig.from_dict(
            {
                "weather": {
                    "latitude": 10.5,
                    "longitude": 106.25,
                    "units": "imperial",
                }
            }
        )
        self.assertAlmostEqual(cfg.weather.latitude, 10.5)
        self.assertAlmostEqual(cfg.weather.longitude, 106.25)
        self.assertEqual(cfg.weather.units, "imperial")
        self.assertIn("[weather]", cfg.to_toml())

    def test_gemini_oauth_uses_bearer_token(self):
        from victoria_brain.llm import GeminiProvider

        provider = GeminiProvider(access_token="oauth-token")
        response = {"candidates": [{"content": {"parts": [{"text": "hello"}]}}]}
        with patch("victoria_brain.http_pool.post") as mock_post:
            mock_resp = MagicMock()
            mock_resp.read.return_value = json.dumps(response).encode("utf-8")
            mock_resp.__enter__.return_value = mock_resp
            mock_post.return_value = mock_resp

            result = provider.generate([{"role": "user", "content": "hi"}])

        self.assertEqual(
            mock_post.call_args.kwargs["headers"]["Authorization"], "Bearer oauth-token"
        )
        self.assertNotIn("key=", mock_post.call_args[0][0])
        self.assertEqual(result.content, "hello")

    def test_google_oauth_config_round_trip(self):
        from victoria_brain.config import AppConfig

        cfg = AppConfig.from_dict(
            {
                "google": {
                    "client_id": "client-id",
                    "client_secret": "client-secret",
                    "refresh_token": "refresh-token",
                }
            }
        )
        self.assertEqual(cfg.google.client_id, "client-id")
        self.assertEqual(cfg.google.client_secret, "client-secret")
        self.assertEqual(cfg.google.refresh_token, "refresh-token")
        toml = cfg.to_toml()
        self.assertIn("[google]", toml)
        self.assertIn('client_id = "client-id"', toml)

        cfg.apply_update(
            {
                "google_client_id": "new-id",
                "google_client_secret": "new-secret",
            }
        )
        self.assertEqual(cfg.google.client_id, "new-id")
        self.assertEqual(cfg.google.client_secret, "new-secret")

    def test_wake_config_round_trip(self):
        from victoria_brain.config import AppConfig

        cfg = AppConfig.from_dict(
            {
                "wake": {
                    "enabled": True,
                    "engine": "phrase",
                    "model_path": "/models/hey_victoria.onnx",
                    "threshold": 0.7,
                    "phrase": "chào victoria",
                }
            }
        )
        self.assertTrue(cfg.wake.enabled)
        self.assertEqual(cfg.wake.engine, "phrase")
        self.assertEqual(cfg.wake.model_path, "/models/hey_victoria.onnx")
        self.assertAlmostEqual(cfg.wake.threshold, 0.7)
        self.assertEqual(cfg.wake.phrase, "chào victoria")
        toml = cfg.to_toml()
        self.assertIn("[wake]", toml)
        self.assertIn("enabled = true", toml)
        self.assertIn('engine = "phrase"', toml)

        invalid = AppConfig.from_dict(
            {
                "wake": {
                    "enabled": "yes",
                    "engine": "unknown",
                    "threshold": 4.0,
                    "phrase": "",
                }
            }
        )
        self.assertFalse(invalid.wake.enabled)
        self.assertEqual(invalid.wake.engine, "openwakeword")
        self.assertAlmostEqual(invalid.wake.threshold, 0.5)
        self.assertEqual(invalid.wake.phrase, "")

    def test_device_name_defaults_and_inherits(self):
        from victoria_brain.config import AppConfig

        cfg = AppConfig.from_dict({})
        self.assertEqual(cfg.device.name, "Victoria")
        self.assertEqual(cfg.effective_spotify_device_name, "Victoria")

        # Legacy "Victoria Speaker" migrates to inherit [device].name.
        legacy = AppConfig.from_dict({"spotify": {"device_name": "Victoria Speaker"}})
        self.assertEqual(legacy.device.name, "Victoria")
        self.assertEqual(legacy.spotify.device_name, "")
        self.assertEqual(legacy.effective_spotify_device_name, "Victoria")

        # User rename propagates to Spotify and persists to TOML.
        cfg.apply_update({"device_name": "Living Room"})
        self.assertEqual(cfg.device.name, "Living Room")
        self.assertEqual(cfg.effective_spotify_device_name, "Living Room")
        toml = cfg.to_toml()
        self.assertIn("[device]", toml)
        self.assertIn('name = "Living Room"', toml)

    def test_speak_test_says_the_greeting(self):
        from victoria_brain.client import DaemonClient

        cfg = AppConfig()
        cfg.i18n.default_language = "en"
        cfg.user.name = "Alex"
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)
        client.tts_engine = MagicMock()
        client._synthesize_and_play = MagicMock()

        client._handle_message(
            IPCMessage("speak_test", {"name": "Alex", "language": "en-US"})
        )
        time.sleep(0.05)
        spoken = client._synthesize_and_play.call_args.args[0]
        self.assertEqual(spoken, "Hello Alex, welcome to your home assistant system.")

        # An empty request falls back to the name saved during setup.
        client._synthesize_and_play.reset_mock()
        client._handle_message(IPCMessage("speak_test", {}))
        time.sleep(0.05)
        spoken = client._synthesize_and_play.call_args.args[0]
        self.assertEqual(spoken, "Hello Alex, welcome to your home assistant system.")

        # Without a TTS engine the test cannot speak; it must not crash.
        client.tts_engine = None
        client._handle_message(IPCMessage("speak_test", {"name": "Alex"}))

    def test_local_llm_service_follows_the_provider(self):
        from victoria_brain.client import DaemonClient

        cfg = AppConfig()
        cfg.brain.default_provider = "gemini"
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)

        with patch("subprocess.run") as run:
            run.return_value = MagicMock(returncode=0, stderr=b"")

            # Nothing to do when the provider did not change.
            client._sync_local_llm("gemini")
            run.assert_not_called()

            cfg.brain.default_provider = "local"
            client._sync_local_llm("gemini")
            self.assertEqual(
                run.call_args.args[0],
                [
                    "systemctl",
                    "--no-block",
                    "start",
                    "victoria-llm.service",
                ],
            )

            cfg.brain.default_provider = "gemini"
            client._sync_local_llm("local")
            self.assertEqual(
                run.call_args.args[0],
                ["systemctl", "--no-block", "stop", "victoria-llm.service"],
            )

            # Falls back to sudo -n if polkit systemctl fails, and logs on failure.
            run.return_value = MagicMock(returncode=1, stderr=b"denied")
            cfg.brain.default_provider = "local"
            client._sync_local_llm("gemini")
            self.assertEqual(
                run.call_args.args[0],
                [
                    "sudo",
                    "-n",
                    "systemctl",
                    "--no-block",
                    "start",
                    "victoria-llm.service",
                ],
            )

    def test_daemon_client_wake_phrase_gate(self):
        from victoria_brain.client import DaemonClient

        cfg = AppConfig()
        cfg.wake.enabled = True
        cfg.wake.engine = "phrase"
        cfg.wake.phrase = "hey victoria"
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)
        sent = []
        client._send_message = sent.append
        client._process_and_reply = MagicMock()
        client._start_wake_word()

        client._handle_message(
            IPCMessage("utterance_transcribed", {"text": "ambient chatter"})
        )
        client._process_and_reply.assert_not_called()
        # The gate must answer, not vanish, so the user can tell it heard them.
        self.assertEqual(sent[-1].msg_type, "assistant_response")
        self.assertEqual(sent[-1].payload["source"], "wake_gate")
        self.assertIn("hey victoria", sent[-1].payload["response"])

        # Idle chatter without a wake phrase must not trigger unprompted TTS.
        client.tts_engine = MagicMock()
        client._synthesize_and_play = MagicMock()
        client._handle_voice_query("still nothing")
        client._synthesize_and_play.assert_not_called()

        client._handle_message(
            IPCMessage(
                "utterance_transcribed",
                {"text": "hey victoria what time is it"},
            )
        )
        client._process_and_reply.assert_called_once_with("what time is it")

        client._process_and_reply.reset_mock()
        client._handle_voice_query("what time is it", wake_triggered=True)
        client._process_and_reply.assert_called_once_with("what time is it")

        client.stop()

    def test_rejected_utterance_resumes_spotify(self):
        from victoria_brain.client import DaemonClient

        spotify = MagicMock()
        spotify.get_playback_state.return_value = MagicMock(is_playing=True)
        spotify.pause.return_value = True
        engine = AssistantEngine(db=self.db)
        engine.spotify_client = spotify
        client = DaemonClient(engine=engine, config=AppConfig())
        client._send_message = MagicMock()
        client.stt_engine = None
        client.tts_engine = None

        # A wake was detected and Spotify was paused for the assistant.
        client._wake_pending = True
        client._wake_pending_at = time.monotonic()
        client._pause_spotify_for_assistant()
        spotify.pause.assert_called_once()

        # Silence arrived: the wake capture is rejected with no transcript.
        client._handle_message(
            IPCMessage("utterance_audio", {"data_base64": "", "continuation": False})
        )
        self.assertFalse(client._wake_pending)
        # Cleared capture must not leave Spotify paused for the next 15 s.
        spotify.resume.assert_called_once()

        client.stop()

    def test_followup_expiry_resumes_spotify(self):
        from victoria_brain.client import DaemonClient

        spotify = MagicMock()
        spotify.get_playback_state.return_value = MagicMock(is_playing=True)
        spotify.pause.return_value = True
        engine = AssistantEngine(db=self.db)
        engine.spotify_client = spotify
        client = DaemonClient(engine=engine, config=AppConfig())
        client._send_message = MagicMock()
        client._wake_listener = None
        client._pause_spotify_for_assistant()

        # The wake prompt opened a follow-up window that then expired.
        client._followup_until = time.monotonic() - 1.0
        client._handle_message(IPCMessage("audio_frame", {"data_base64": ""}))
        self.assertEqual(client._followup_until, 0.0)
        spotify.resume.assert_called_once()

        client.stop()

    def test_provider_order_follows_configured_default(self):
        from victoria_brain.cli import build_providers_for_engine

        cfg = AppConfig()
        cfg.providers.gemini.api_key = "gemini-key"
        cfg.providers.openai.api_key = "openai-key"
        cfg.providers.groq.api_key = "groq-key"

        cfg.brain.default_provider = "groq"
        router, _, _ = build_providers_for_engine(cfg)
        self.assertEqual(len(router.providers), 3)
        self.assertEqual(router.providers[0].name, "groq")

        cfg.providers.ollama.max_tokens = 96
        cfg.brain.default_provider = "local"
        router, _, _ = build_providers_for_engine(cfg)
        self.assertEqual(len(router.providers), 1)
        self.assertEqual(router.providers[0].name, "ollama_local")
        self.assertEqual(router.providers[0].max_tokens, 96)

        cfg.brain.default_provider = "openai"
        router, _, _ = build_providers_for_engine(cfg)
        self.assertEqual(len(router.providers), 3)
        self.assertEqual(router.providers[0].name, "openai")

    def test_display_config_round_trip(self):
        from victoria_brain.config import AppConfig

        cfg = AppConfig.from_dict(
            {
                "display": {
                    "dim_after_seconds": 30,
                    "blank_after_seconds": 0,
                    "wake_on_voice": False,
                }
            }
        )
        self.assertEqual(cfg.display.dim_after_seconds, 30)
        self.assertEqual(cfg.display.blank_after_seconds, 0)
        self.assertFalse(cfg.display.wake_on_voice)
        toml = cfg.to_toml()
        self.assertIn("[display]", toml)
        self.assertIn("dim_after_seconds = 30", toml)
        self.assertIn("wake_on_voice = false", toml)

        invalid = AppConfig.from_dict(
            {
                "display": {
                    "dim_after_seconds": -1,
                    "blank_after_seconds": "never",
                    "wake_on_voice": "no",
                }
            }
        )
        self.assertEqual(invalid.display.dim_after_seconds, 60)
        self.assertEqual(invalid.display.blank_after_seconds, 180)
        self.assertTrue(invalid.display.wake_on_voice)

        cfg.apply_update({"dim_after_seconds": 300, "blank_after_seconds": 600})
        self.assertEqual(cfg.display.dim_after_seconds, 300)
        self.assertEqual(cfg.display.blank_after_seconds, 600)

    def test_daemon_client_config_update_message(self):
        from victoria_brain.client import DaemonClient

        cfg = AppConfig()
        cfg.loaded_path = os.path.join(self.tmp_dir.name, "victoria.toml")
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)
        msg = IPCMessage(
            "config_update",
            {
                "gemini_api_key": "new_gemini_key",
                "groq_api_key": "gsk_new",
                "groq_model": "llama-new",
                "smarthome_provider": "mqtt",
            },
        )
        client._handle_message(msg)
        self.assertEqual(cfg.providers.gemini.api_key, "new_gemini_key")
        self.assertEqual(cfg.providers.groq.api_key, "gsk_new")
        self.assertEqual(cfg.providers.groq.model, "llama-new")
        self.assertEqual(cfg.smarthome.provider, "mqtt")

    def test_optimize_runtime_gc(self):
        import gc

        from victoria_brain.cli import optimize_runtime_gc

        optimize_runtime_gc()
        self.assertEqual(gc.get_threshold()[0], 50000)

    def test_config_save_file_permissions(self):
        cfg = AppConfig()
        dest = Path(self.tmp_dir.name) / "secure" / "victoria.toml"
        saved = cfg.save(dest)
        mode = oct(saved.stat().st_mode & 0o777)
        self.assertEqual(mode, "0o600")
        parent_mode = oct(saved.parent.stat().st_mode & 0o777)
        self.assertEqual(parent_mode, "0o700")

    def test_db_file_permissions(self):
        db_path = Path(self.tmp_dir.name) / "test_secure.db"
        AssistantDB(db_path=db_path)
        mode = oct(db_path.stat().st_mode & 0o777)
        self.assertEqual(mode, "0o600")

    def test_engine_llm_rate_limiting(self):
        from victoria_brain.llm import BaseLLMProvider, LLMResponse

        class MockSlowProvider(BaseLLMProvider):
            @property
            def name(self) -> str:
                return "mock_slow"

            def generate(self, messages, temperature=0.7):
                return LLMResponse(
                    content="ok", provider="mock", model="m", latency_ms=1.0
                )

        engine = AssistantEngine(
            db=self.db,
            router=MultiProviderRouter([MockSlowProvider()]),
            min_llm_interval_seconds=0.1,
        )
        t0 = time.monotonic()
        engine.process_query("what is the capital of mars")
        engine.process_query("how far away is the moon")
        t1 = time.monotonic()
        self.assertGreaterEqual(t1 - t0, 0.09)

    def test_daemon_client_max_line_length(self):
        import io

        from victoria_brain.client import DaemonClient

        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine)
        client.MAX_LINE_LENGTH = 10

        class MockSocket:
            def makefile(self, mode, encoding):
                return io.StringIO("a" * 50 + "\n")

        client._running = True
        client._read_stream(MockSocket())
        # Stream read should terminate safely without unhandled exception

    def test_tts_plays_through_daemon_when_connected(self):
        from victoria_brain.client import DaemonClient

        tts = MagicMock()
        tts.synthesize_to_bytes.return_value = b"RIFF0000WAVE"
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, tts_engine=tts)
        sent = []
        client._send_message = sent.append
        client._sock = object()

        client._synthesize_and_play("hello")

        tts.speak.assert_not_called()
        tts.synthesize_to_bytes.assert_called_once_with("hello")
        self.assertEqual(sent[0].msg_type, "play_audio")
        self.assertEqual(sent[0].payload["format"], "wav")

    def test_tts_speaks_locally_without_daemon(self):
        from victoria_brain.client import DaemonClient

        tts = MagicMock()
        tts.synthesize_to_bytes.return_value = b"RIFF0000WAVE"
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, tts_engine=tts)
        client._sock = None

        client._synthesize_and_play("hello")

        tts.speak.assert_called_once_with("hello")

    def test_cli_subcommand_config_argument(self):
        from victoria_brain.cli import build_parser

        parser = build_parser()
        # Test --config before subcommand
        args1 = parser.parse_args(
            ["--config", "/etc/victoria/victoria.toml", "connect"]
        )
        self.assertEqual(args1.config, "/etc/victoria/victoria.toml")
        self.assertEqual(args1.command, "connect")

        # Test --config after subcommand (as passed by systemd unit)
        args2 = parser.parse_args(
            ["connect", "--config", "/etc/victoria/victoria.toml"]
        )
        self.assertEqual(args2.config, "/etc/victoria/victoria.toml")
        self.assertEqual(args2.command, "connect")

    def test_hook_registry_reregister_preserves_order(self):
        from victoria_brain.hooks.base import BaseHook, HookRegistry, HookResult

        class _DummyHook(BaseHook):
            def __init__(self, hook_name: str) -> None:
                self._name = hook_name

            @property
            def name(self) -> str:
                return self._name

            def can_handle(self, query: str) -> bool:
                return False

            def execute(self, query: str, context: dict) -> HookResult:
                return HookResult(handled=False)

        registry = HookRegistry()
        registry.register(_DummyHook("spotify"))
        registry.register(_DummyHook("documents"))
        registry.register(_DummyHook("spotify"))
        self.assertEqual(registry.registered_names, ["spotify", "documents"])

    def test_db_folded_cache_and_batch_upsert_devices(self):
        self.db.cache_answer("Bật đèn phòng khách", "Đã bật đèn.", source="smarthome")
        hit = self.db.get_cached_answer("bat den phong khach")
        self.assertIsNotNone(hit)
        self.assertEqual(hit.answer, "Đã bật đèn.")

        self.db.upsert_devices(
            [
                {
                    "device_id": "light.living",
                    "name": "Living Room Light",
                    "device_type": "light",
                    "state": "on",
                    "room": "living_room",
                    "attributes": {"brightness": 80},
                },
                {
                    "device_id": "climate.ac",
                    "name": "AC",
                    "device_type": "climate",
                    "state": "cool",
                    "room": "bedroom",
                    "attributes": {"temperature": 24},
                },
            ]
        )
        devices = {d["id"]: d for d in self.db.list_devices()}
        self.assertEqual(devices["light.living"]["state"], "on")
        self.assertEqual(devices["climate.ac"]["attributes"]["temperature"], 24)

    def test_suppress_spotify_resume_clears_when_not_paused(self):
        from victoria_brain.client import DaemonClient

        spotify = MagicMock()
        spotify.get_playback_state.return_value = MagicMock(is_playing=True)
        spotify.pause.return_value = True
        spotify.resume.return_value = True

        engine = AssistantEngine(db=self.db, spotify_client=spotify)
        client = DaemonClient(engine=engine)
        client._suppress_spotify_resume = True
        client._spotify_paused_for_assistant = False

        client._resume_spotify_after_assistant()
        self.assertFalse(client._suppress_spotify_resume)
        spotify.resume.assert_not_called()

        client._pause_spotify_for_assistant()
        self.assertTrue(client._spotify_paused_for_assistant)
        client._resume_spotify_after_assistant()
        spotify.resume.assert_called_once()

    def test_display_dpi_and_font_scale_config_roundtrip(self):
        import tempfile
        from pathlib import Path

        from victoria_brain.config import AppConfig

        with tempfile.TemporaryDirectory() as td:
            cfg_path = Path(td) / "victoria.toml"
            cfg = AppConfig()
            cfg.apply_update(
                {
                    "display_dpi": 420,
                    "display_scale": 1.15,
                    "font_scale": 1.30,
                }
            )
            cfg.save(cfg_path)
            reloaded = AppConfig.from_file(cfg_path)
            self.assertEqual(reloaded.display.display_dpi, 420)
            self.assertAlmostEqual(reloaded.display.display_scale, 1.15, places=2)
            self.assertAlmostEqual(reloaded.display.font_scale, 1.30, places=2)

    def test_get_recent_history_respects_max_age_seconds(self):
        db = AssistantDB(":memory:")
        db.log_turn("s1", "hello", "hi there")
        recent = db.get_recent_history("s1", limit=10, max_age_seconds=3600)
        self.assertEqual(len(recent), 2)
        self.assertEqual(recent[0]["content"], "hello")
        self.assertEqual(recent[1]["content"], "hi there")

        with db._connect() as conn:
            conn.execute(
                "UPDATE conversation_history SET created_at = ? WHERE session_id = ?",
                (time.time() - 7200, "s1"),
            )
        expired = db.get_recent_history("s1", limit=10, max_age_seconds=3600)
        self.assertEqual(expired, [])

    def test_start_listening_cancels_inflight_tts_synthesis(self):
        from victoria_brain.client import DaemonClient

        db = AssistantDB(":memory:")
        engine = AssistantEngine(db=db, router=MultiProviderRouter([OllamaProvider()]))
        tts = MagicMock()
        client = DaemonClient(engine=engine, tts_engine=tts)
        client._sock = MagicMock()
        sent = []
        client._send_message = sent.append

        def slow_synth(_text):
            client._handle_message(IPCMessage("start_listening", {}))
            return b"RIFF0000WAVE"

        tts.synthesize_to_bytes.side_effect = slow_synth
        client._synthesize_and_play("hello", gen=client._tts_gen)
        self.assertFalse(any(m.msg_type == "play_audio" for m in sent))

    def test_clock_time_alarm_and_navigation_hooks(self):
        engine = AssistantEngine(
            db=self.db, router=MultiProviderRouter([OllamaProvider()])
        )

        res_nav = engine.process_query("open settings")
        self.assertEqual(res_nav.source, "hook")
        self.assertEqual((res_nav.metadata or {}).get("navigate"), "settings")

        res_alarm = engine.process_query("set an alarm for 7:30 am")
        self.assertEqual(res_alarm.source, "hook")
        self.assertIn("alarm_id", res_alarm.metadata or {})

        res_alarm_vi = engine.process_query("đặt báo thức 7 giờ sáng")
        self.assertEqual(res_alarm_vi.source, "hook")
        self.assertIn("alarm_id", res_alarm_vi.metadata or {})

        res_nav_timers = engine.process_query("open timers")
        self.assertEqual((res_nav_timers.metadata or {}).get("navigate"), "timers")

        res_nav_timers_vi = engine.process_query("mở hẹn giờ")
        self.assertEqual((res_nav_timers_vi.metadata or {}).get("navigate"), "timers")

        res_rem_clock = engine.process_query("remind me to take medicine at 8 pm")
        self.assertEqual(res_rem_clock.source, "hook")
        self.assertIn("alarm_id", res_rem_clock.metadata or {})

        from datetime import datetime

        from victoria_brain.timers import parse_clock_time

        fixed_now = datetime(2026, 12, 18, 10, 0, 0).timestamp()
        self.assertEqual(
            parse_clock_time("đặt báo thức 7 giờ 30 sáng", now=fixed_now), 77400
        )
        self.assertEqual(
            parse_clock_time("đặt báo thức 7 giờ rưỡi sáng", now=fixed_now), 77400
        )
        self.assertEqual(
            parse_clock_time("đặt báo thức 8 giờ tối", now=fixed_now), 36000
        )
        self.assertIsNone(parse_clock_time("set an alarm for 5", now=fixed_now))
        self.assertIsNone(parse_clock_time("set an alarm for 25:00", now=fixed_now))

        # Vietnamese "của" must not be hijacked as "cửa" (front door lock)
        res_vi_sp = engine.hooks.dispatch(
            "mở bài Lạc Trôi trên spotify của Sơn Tùng", {"db": self.db}
        )
        self.assertNotEqual((res_vi_sp.data or {}).get("device_id"), "lock.front_door")

    def test_multichunk_tts_streams_queue_and_more_flags(self):
        from victoria_brain.client import DaemonClient

        engine = AssistantEngine(
            db=self.db, router=MultiProviderRouter([OllamaProvider()])
        )
        tts = MagicMock()
        tts.synthesize_to_bytes.return_value = b"RIFF0000WAVE"
        client = DaemonClient(engine=engine, tts_engine=tts)
        client._sock = MagicMock()
        sent = []
        client._send_message = sent.append

        long_reply = ("First sentence is long enough to force splitting. " * 8).strip()
        client._synthesize_and_play(long_reply, gen=client._tts_gen)
        audio_msgs = [m for m in sent if m.msg_type == "play_audio"]
        self.assertGreaterEqual(len(audio_msgs), 2)
        self.assertFalse(audio_msgs[0].payload["queue"])
        self.assertTrue(audio_msgs[0].payload["more"])
        self.assertTrue(audio_msgs[-1].payload["queue"])
        self.assertFalse(audio_msgs[-1].payload["more"])

    def test_pulse_ducking_skips_spotify_http_pause_and_restores_volume(self):
        from victoria_brain.client import DaemonClient

        spotify = MagicMock()
        engine = AssistantEngine(
            db=self.db,
            router=MultiProviderRouter([OllamaProvider()]),
            spotify_client=spotify,
        )
        client = DaemonClient(engine=engine)
        with tempfile.NamedTemporaryFile() as fake_sock:
            client._pulse_socket = fake_sock.name
            ok_proc = MagicMock(returncode=0)
            with (
                patch("shutil.which", return_value="/usr/bin/pactl"),
                patch("subprocess.run", return_value=ok_proc) as run_mock,
            ):
                client._pause_spotify_for_assistant()
                self.assertTrue(client._pulse_ducked)
                spotify.pause.assert_not_called()
                self.assertEqual(
                    run_mock.call_args[0][0],
                    ["/usr/bin/pactl", "set-sink-volume", "victoria_sink", "20%"],
                )

                client._suppress_spotify_resume = True
                client._resume_spotify_after_assistant()
                self.assertFalse(client._pulse_ducked)
                spotify.resume.assert_not_called()
                self.assertEqual(
                    run_mock.call_args[0][0],
                    ["/usr/bin/pactl", "set-sink-volume", "victoria_sink", "100%"],
                )

    def test_playing_audio_frame_feeds_wake_listener_only(self):
        import base64

        from victoria_brain.client import DaemonClient

        engine = AssistantEngine(
            db=self.db, router=MultiProviderRouter([OllamaProvider()])
        )
        client = DaemonClient(engine=engine)
        b64 = base64.b64encode(b"\x01\x00" * 512).decode("ascii")

        vad = MagicMock()
        client._vad_listener = vad
        client._handle_message(
            IPCMessage("audio_frame", {"data_base64": b64, "playing": True})
        )
        vad.feed.assert_not_called()

        wake = MagicMock()
        client._wake_listener = wake
        client._handle_message(
            IPCMessage("audio_frame", {"data_base64": b64, "playing": True})
        )
        wake.feed.assert_called_once()

    def test_active_notes_injected_into_llm_system_prompt(self):
        self.db.add_note("Buy oat milk")
        captured: dict = {}

        class CaptureProvider(OllamaProvider):
            def generate(self, messages, temperature=0.7, on_token=None):
                captured["messages"] = messages
                return LLMResponse("Noted.", self.name, self.model, 1.0)

        engine = AssistantEngine(
            db=self.db,
            router=MultiProviderRouter([CaptureProvider()]),
        )
        res = engine.process_query("what should I remember to buy?")
        self.assertEqual(res.response, "Noted.")
        self.assertIn("Buy oat milk", captured["messages"][0]["content"])


if __name__ == "__main__":
    unittest.main()
