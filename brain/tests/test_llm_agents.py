#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import os
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

from victoria_brain.cli import (
    build_providers_for_engine,
    is_local_ollama_url,
    reload_engine_providers,
)
from victoria_brain.client import DaemonClient
from victoria_brain.config import (
    DEFAULT_GEMINI_MODEL,
    AppConfig,
    normalize_provider_name,
)
from victoria_brain.db import AssistantDB
from victoria_brain.engine import AssistantEngine
from victoria_brain.llm import GeminiProvider, OllamaProvider, OpenAICompatibleProvider
from victoria_brain.setup_portal import render_portal_html


def _mock_urlopen_response(payload: dict) -> MagicMock:
    resp = MagicMock()
    resp.read.return_value = json.dumps(payload).encode("utf-8")
    resp.__enter__.return_value = resp
    return resp


class TestLLMAgentsAndConfig(unittest.TestCase):
    def setUp(self):
        self.tmp_dir = tempfile.TemporaryDirectory()
        self.db_path = Path(self.tmp_dir.name) / "test.db"
        self.db = AssistantDB(self.db_path)

    def tearDown(self):
        self.db.close()
        self.tmp_dir.cleanup()

    def test_provider_alias_normalization(self):
        self.assertEqual(normalize_provider_name("ollama"), "local")
        self.assertEqual(normalize_provider_name("  OLLAMA  "), "local")
        self.assertEqual(normalize_provider_name("Gemini"), "gemini")
        self.assertEqual(normalize_provider_name("unknown"), "")
        self.assertEqual(normalize_provider_name(123), "")

        cfg = AppConfig.from_dict({"brain": {"default_provider": "ollama"}})
        self.assertEqual(cfg.brain.default_provider, "local")
        self.assertEqual(cfg.providers.gemini.model, DEFAULT_GEMINI_MODEL)

        cfg.apply_update({"llm_provider": "  Ollama "})
        self.assertEqual(cfg.brain.default_provider, "local")

        html_page = render_portal_html({"llm_provider": "ollama"})
        self.assertIn('id="llm_provider" value="local"', html_page)

    def test_offline_mode_never_falls_back_to_cloud_providers(self):
        cfg = AppConfig()
        cfg.brain.default_provider = "local"
        cfg.providers.gemini.api_key = "gem-secret"
        cfg.providers.openai.api_key = "oai-secret"
        cfg.providers.groq.api_key = "groq-secret"

        router, _, _ = build_providers_for_engine(cfg)
        self.assertEqual([p.name for p in router.providers], ["ollama_local"])

        with patch(
            "victoria_brain.http_pool.post", side_effect=OSError("offline")
        ) as mock_open:
            with self.assertRaises(RuntimeError):
                router.route_request([{"role": "user", "content": "private usb note"}])
        self.assertEqual(mock_open.call_count, 1)
        called_url = mock_open.call_args[0][0]
        self.assertTrue(called_url.startswith("http://localhost:11434/v1/"))

    def test_remote_lan_ollama_normalization_api_key_and_systemd_lifecycle(self):
        self.assertTrue(is_local_ollama_url("http://localhost:11434/v1"))
        self.assertTrue(is_local_ollama_url("http://127.0.0.1:11434"))
        self.assertTrue(is_local_ollama_url("http://[::1]:11434/v1"))
        self.assertFalse(is_local_ollama_url("http://192.168.1.50:11434"))

        provider = OllamaProvider(
            base_url="http://192.168.1.50:11434/",
            model="qwen2.5:7b",
            api_key="lan-secret",
        )
        self.assertEqual(provider.base_url, "http://192.168.1.50:11434/v1")
        with patch(
            "victoria_brain.http_pool.post",
            return_value=_mock_urlopen_response(
                {"choices": [{"message": {"content": "lan reply"}}]}
            ),
        ) as mock_open:
            res = provider.generate([{"role": "user", "content": "hello"}])
        self.assertEqual(res.content, "lan reply")
        self.assertEqual(
            mock_open.call_args[0][0], "http://192.168.1.50:11434/v1/chat/completions"
        )
        self.assertEqual(
            mock_open.call_args.kwargs["headers"]["Authorization"], "Bearer lan-secret"
        )

        # Cloud primary with remote LAN Ollama includes LAN Ollama as fallback.
        cfg = AppConfig()
        cfg.brain.default_provider = "gemini"
        cfg.providers.gemini.api_key = "gem-key"
        cfg.providers.ollama.base_url = "http://192.168.1.50:11434"
        cfg.providers.ollama.api_key = "lan-secret"
        router, _, _ = build_providers_for_engine(cfg)
        self.assertEqual(
            [p.name for p in router.providers],
            [f"google_{DEFAULT_GEMINI_MODEL}", "ollama_local"],
        )
        self.assertEqual(router.providers[1].api_key, "lan-secret")

        # Switching to remote LAN Ollama must NOT start local victoria-llm.service,
        # and switching from localhost Ollama to remote LAN Ollama must STOP it.
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)
        with patch("subprocess.run") as mock_run:
            mock_run.return_value = MagicMock(returncode=0, stderr=b"")
            cfg.brain.default_provider = "local"
            cfg.providers.ollama.base_url = "http://192.168.1.50:11434"
            client._sync_local_llm("gemini", "http://localhost:11434/v1")
            mock_run.assert_not_called()

            client._sync_local_llm("local", "http://localhost:11434/v1")
            self.assertEqual(
                mock_run.call_args.args[0],
                ["systemctl", "--no-block", "stop", "victoria-llm.service"],
            )

    def test_gemini_system_instruction_and_blocked_response_guard(self):
        provider = GeminiProvider(api_key="test-key")
        with patch(
            "victoria_brain.http_pool.post",
            return_value=_mock_urlopen_response(
                {"candidates": [{"content": {"parts": [{"text": "Concise answer"}]}}]}
            ),
        ) as mock_open:
            res = provider.generate(
                [
                    {"role": "system", "content": "Be brief."},
                    {"role": "user", "content": "Hello"},
                    {"role": "assistant", "content": "Hi"},
                    {"role": "user", "content": "Status?"},
                ]
            )
        self.assertEqual(res.content, "Concise answer")
        sent_body = json.loads(mock_open.call_args.kwargs["data"].decode("utf-8"))
        self.assertEqual(
            sent_body["systemInstruction"], {"parts": [{"text": "Be brief."}]}
        )
        self.assertEqual(
            [c["role"] for c in sent_body["contents"]], ["user", "model", "user"]
        )

        # Blocked response with no candidates raises informative RuntimeError.
        with patch(
            "victoria_brain.http_pool.post",
            return_value=_mock_urlopen_response(
                {"promptFeedback": {"blockReason": "SAFETY"}}
            ),
        ):
            with self.assertRaises(RuntimeError) as ctx:
                provider.generate([{"role": "user", "content": "test"}])
        self.assertIn("no candidates", str(ctx.exception))

        # Candidate with missing text raises informative RuntimeError.
        with patch(
            "victoria_brain.http_pool.post",
            return_value=_mock_urlopen_response(
                {"candidates": [{"finishReason": "SAFETY", "content": {}}]}
            ),
        ):
            with self.assertRaises(RuntimeError) as ctx:
                provider.generate([{"role": "user", "content": "test"}])
        self.assertIn("SAFETY", str(ctx.exception))

    def test_gemini_lazy_oauth_refresh_after_offline_boot(self):
        cfg = AppConfig()
        cfg.brain.default_provider = "gemini"
        cfg.google.client_id = "cid"
        cfg.google.client_secret = "csecret"
        cfg.google.refresh_token = "rtok"

        with patch("victoria_brain.cli.refresh_google_access_token", return_value=None):
            router, _, _ = build_providers_for_engine(cfg)

        self.assertEqual(len(router.providers), 1)
        gemini = router.providers[0]
        self.assertIsInstance(gemini, GeminiProvider)

        # Network recovers later: first generate() refreshes lazily.
        with (
            patch(
                "victoria_brain.cli.refresh_google_access_token",
                return_value="fresh-token",
            ),
            patch(
                "victoria_brain.http_pool.post",
                return_value=_mock_urlopen_response(
                    {"candidates": [{"content": {"parts": [{"text": "recovered"}]}}]}
                ),
            ) as mock_open,
        ):
            res = gemini.generate([{"role": "user", "content": "ping"}])

        self.assertEqual(res.content, "recovered")
        self.assertEqual(
            mock_open.call_args.kwargs["headers"]["Authorization"], "Bearer fresh-token"
        )

    def test_openai_none_content_guard(self):
        provider = OpenAICompatibleProvider(name="openai", api_key="sk-test")
        with patch(
            "victoria_brain.http_pool.post",
            return_value=_mock_urlopen_response(
                {
                    "choices": [
                        {
                            "finish_reason": "tool_calls",
                            "message": {"role": "assistant", "content": None},
                        }
                    ]
                }
            ),
        ):
            with self.assertRaises(RuntimeError) as ctx:
                provider.generate([{"role": "user", "content": "hi"}])
        self.assertIn("empty message content", str(ctx.exception))

    def test_http_pool_reuses_session_and_raises_http_error(self):
        import urllib.error

        from victoria_brain import http_pool

        self.assertIs(http_pool.get_session(), http_pool.get_session())

        fake_resp = MagicMock()
        fake_resp.status_code = 401
        fake_resp.reason = "Unauthorized"
        fake_resp.headers = {}
        fake_resp.content = b"expired"
        with patch.object(http_pool.get_session(), "post", return_value=fake_resp):
            with self.assertRaises(urllib.error.HTTPError) as ctx:
                with http_pool.post("https://example.invalid/test", data=b"{}"):
                    pass
        self.assertEqual(ctx.exception.code, 401)
        fake_resp.close.assert_called_once()

    def test_config_validation_and_atomic_rollback_on_save_error(self):
        cfg = AppConfig()
        cfg.loaded_path = str(Path(self.tmp_dir.name) / "victoria.toml")
        cfg.brain.default_provider = "gemini"
        cfg.providers.gemini.api_key = "keep-key"
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)

        ok, msg = client._apply_config_update({"llm_provider": "invalid_ai"})
        self.assertFalse(ok)
        self.assertIn("Unsupported LLM provider", msg)

        ok, msg = client._apply_config_update({"gemini_api_key": "abc\ndef"})
        self.assertFalse(ok)
        self.assertIn("newline", msg)

        ok, msg = client._apply_config_update({"ollama_endpoint": "ftp://bad.local"})
        self.assertFalse(ok)
        self.assertIn("http://", msg)

        ok, msg = client._apply_config_update({"openai_model": 42})
        self.assertFalse(ok)
        self.assertIn("string", msg)

        with patch.object(cfg, "save", side_effect=OSError("disk full")):
            ok, msg = client._apply_config_update(
                {"llm_provider": "openai", "gemini_api_key": ""}
            )
        self.assertFalse(ok)
        self.assertIn("disk full", msg)
        self.assertEqual(cfg.brain.default_provider, "gemini")
        self.assertEqual(cfg.providers.gemini.api_key, "keep-key")

    def test_hot_reload_system_prompt_and_answer_cache_invalidation(self):
        cfg = AppConfig()
        cfg.loaded_path = str(Path(self.tmp_dir.name) / "victoria.toml")
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)

        self.db.cache_answer("what is the capital of france", "Paris", source="llm")
        self.assertIsNotNone(self.db.get_cached_answer("what is the capital of france"))

        ok, _ = client._apply_config_update(
            {
                "llm_provider": "openai",
                "gemini_model": "gemini-2.5-flash",
                "system_prompt": "Always respond in haiku.",
            }
        )
        self.assertTrue(ok)
        self.assertEqual(engine.system_prompt, "Always respond in haiku.")
        self.assertEqual(cfg.providers.gemini.model, "gemini-2.5-flash")
        self.assertIsNone(self.db.get_cached_answer("what is the capital of france"))

        cfg.brain.system_prompt = "Custom reload prompt."
        reload_engine_providers(engine, cfg)
        self.assertEqual(engine.system_prompt, "Custom reload prompt.")

    def test_google_oauth_env_fallback_switches_to_gemini_and_cancels_old_poller(self):
        cfg = AppConfig()
        cfg.loaded_path = str(Path(self.tmp_dir.name) / "victoria.toml")
        cfg.brain.default_provider = "local"
        cfg.providers.gemini.api_key = "stale-key"
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)
        sent = []
        client._send_message = sent.append

        poll_calls = []

        def fake_poll(**kwargs):
            poll_calls.append(kwargs)

        with (
            patch.dict(
                os.environ,
                {"GOOGLE_CLIENT_ID": "env-cid", "GOOGLE_CLIENT_SECRET": "env-secret"},
                clear=False,
            ),
            patch(
                "victoria_brain.auth.initiate_google_device_flow",
                return_value={
                    "success": True,
                    "user_code": "ABCD-1234",
                    "device_code": "dev-1",
                    "expires_in": 300,
                    "interval": 1,
                },
            ),
            patch(
                "victoria_brain.auth.poll_google_device_token", side_effect=fake_poll
            ),
            patch(
                "subprocess.run", return_value=MagicMock(returncode=0, stderr=b"")
            ) as mock_run,
        ):
            client._start_google_oauth()
            client._start_google_oauth()
            # Give daemon threads a moment to enter fake_poll.
            threading.Event().wait(0.05)

            self.assertEqual(len(poll_calls), 2)
            self.assertTrue(poll_calls[0]["stop_event"].is_set())
            self.assertFalse(poll_calls[1]["stop_event"].is_set())

            # Old poller callback must be ignored; latest poller callback succeeds.
            poll_calls[0]["on_success"]({"refresh_token": "old-tok"})
            self.assertEqual(cfg.google.refresh_token, "")

            poll_calls[1]["on_success"]({"refresh_token": "new-tok"})
            self.assertEqual(cfg.google.refresh_token, "new-tok")
            self.assertEqual(cfg.brain.default_provider, "gemini")
            self.assertEqual(cfg.providers.gemini.api_key, "")
            self.assertEqual(
                mock_run.call_args.args[0],
                ["systemctl", "--no-block", "stop", "victoria-llm.service"],
            )

    def test_portal_snapshot_and_html_include_new_llm_fields(self):
        cfg = AppConfig()
        cfg.providers.gemini.model = "gemini-2.5-flash"
        cfg.providers.openai.base_url = "https://proxy.example.com/v1"
        cfg.providers.ollama.api_key = "secret"
        cfg.google.client_id = "gid"
        cfg.google.refresh_token = "gtok"
        engine = AssistantEngine(db=self.db)
        client = DaemonClient(engine=engine, config=cfg)

        snap = client._portal_snapshot()
        self.assertEqual(snap["gemini_model"], "gemini-2.5-flash")
        self.assertEqual(snap["openai_base_url"], "https://proxy.example.com/v1")
        self.assertTrue(snap["has_ollama_api_key"])
        self.assertTrue(snap["has_google_oauth"])

        page = render_portal_html(snap)
        self.assertIn("gemini-2.5-flash", page)
        self.assertIn("https://proxy.example.com/v1", page)
        self.assertIn("ollama_api_key", page)
        self.assertIn("Google OAuth", page)
        self.assertIn("clear_gemini_api_key", page)


if __name__ == "__main__":
    unittest.main()
