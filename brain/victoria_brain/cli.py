#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import argparse
import gc
import logging
import os
import sys
import threading
import time
import urllib.parse
from pathlib import Path
from typing import Optional, Tuple

from .auth import refresh_google_access_token
from .client import DaemonClient
from .config import DEFAULT_GEMINI_MODEL, AppConfig, normalize_provider_name
from .db import AssistantDB
from .engine import DEFAULT_SYSTEM_PROMPT, AssistantEngine
from .i18n import get_i18n
from .llm import (
    GeminiProvider,
    MultiProviderRouter,
    OllamaProvider,
    OpenAICompatibleProvider,
)
from .smarthome import (
    HomeAssistantClient,
    SmartHomeManager,
    TuyaIRClient,
    UnconfiguredSmartHomeClient,
)
from .speech import create_stt_engine, create_tts_engine
from .spotify import (
    BaseSpotifyClient,
    SoloistClient,
    SpotifyWebClient,
    UnconfiguredSpotifyClient,
)


def optimize_runtime_gc() -> None:
    """Tune GC thresholds and freeze immutable objects to prevent latency spikes."""
    gc.set_threshold(50000, 10, 10)
    if hasattr(gc, "freeze"):
        gc.freeze()


def is_local_ollama_url(url: str) -> bool:
    raw = (url or "").strip()
    if not raw:
        return True
    if "://" not in raw:
        raw = f"http://{raw}"
    host = (urllib.parse.urlparse(raw).hostname or "").strip().lower()
    return host in {"localhost", "127.0.0.1", "::1"}


def build_providers_for_engine(
    config: Optional[AppConfig] = None,
    db: Optional[AssistantDB] = None,
) -> Tuple[MultiProviderRouter, SmartHomeManager, BaseSpotifyClient]:
    router = MultiProviderRouter()
    providers = {}

    # Gemini
    gemini_key = (config.providers.gemini.api_key if config else "") or os.environ.get(
        "GEMINI_API_KEY", ""
    )
    google_client_id = config.google.client_id if config else ""
    google_client_secret = config.google.client_secret if config else ""
    google_refresh_token = config.google.refresh_token if config else ""
    has_google_oauth = bool(
        not gemini_key and google_client_id and google_refresh_token
    )
    gemini_access_token = ""
    if has_google_oauth:
        gemini_access_token = (
            refresh_google_access_token(
                google_client_id,
                google_client_secret,
                google_refresh_token,
            )
            or ""
        )
    if gemini_key or has_google_oauth:
        model = (
            config.providers.gemini.model
            if config and config.providers.gemini.model
            else DEFAULT_GEMINI_MODEL
        )
        gemini_max_tokens = config.providers.gemini.max_tokens if config else 0
        if has_google_oauth:
            gemini_provider = GeminiProvider(
                access_token=gemini_access_token,
                model=model,
                max_tokens=gemini_max_tokens,
            )
            gemini_provider.set_token_refresh(
                lambda: refresh_google_access_token(
                    google_client_id,
                    google_client_secret,
                    google_refresh_token,
                )
            )
            providers["gemini"] = gemini_provider
        else:
            providers["gemini"] = GeminiProvider(
                api_key=gemini_key, model=model, max_tokens=gemini_max_tokens
            )

    # OpenAI
    openai_key = (config.providers.openai.api_key if config else "") or os.environ.get(
        "OPENAI_API_KEY", ""
    )
    if openai_key:
        model = (
            config.providers.openai.model
            if config and config.providers.openai.model
            else "gpt-4o-mini"
        )
        base_url = (
            config.providers.openai.base_url
            if config and config.providers.openai.base_url
            else "https://api.openai.com/v1"
        )
        providers["openai"] = OpenAICompatibleProvider(
            name="openai",
            api_key=openai_key,
            base_url=base_url,
            model=model,
            max_tokens=config.providers.openai.max_tokens if config else 0,
        )

    # Groq
    groq_key = (config.providers.groq.api_key if config else "") or os.environ.get(
        "GROQ_API_KEY", ""
    )
    if groq_key:
        model = (
            config.providers.groq.model
            if config and config.providers.groq.model
            else "llama-3.3-70b-versatile"
        )
        base_url = (
            config.providers.groq.base_url
            if config and config.providers.groq.base_url
            else "https://api.groq.com/openai/v1"
        )
        providers["groq"] = OpenAICompatibleProvider(
            name="groq",
            api_key=groq_key,
            base_url=base_url,
            model=model,
            max_tokens=config.providers.groq.max_tokens if config else 0,
        )

    # Ollama Local / LAN
    ollama_url = (
        config.providers.ollama.base_url
        if config and config.providers.ollama.base_url
        else "http://localhost:11434/v1"
    )
    ollama_model = (
        config.providers.ollama.model
        if config and config.providers.ollama.model
        else "qwen2.5:0.5b"
    )
    ollama_max_tokens = config.providers.ollama.max_tokens if config else 128
    ollama_api_key = (
        config.providers.ollama.api_key
        if config and config.providers.ollama.api_key
        else "ollama"
    )
    providers["local"] = OllamaProvider(
        base_url=ollama_url,
        model=ollama_model,
        max_tokens=ollama_max_tokens,
        api_key=ollama_api_key,
    )

    preferred = (
        normalize_provider_name(config.brain.default_provider)
        if config and config.brain.default_provider
        else "gemini"
    ) or "gemini"
    if preferred == "local":
        router.add_provider(providers["local"])
    else:
        order = [preferred] + [
            name for name in ("gemini", "openai", "groq") if name != preferred
        ]
        for name in order:
            provider = providers.get(name)
            if provider is not None:
                router.add_provider(provider)
        if not is_local_ollama_url(ollama_url):
            router.add_provider(providers["local"])

    print(
        "[INFO] LLM provider order: "
        + ", ".join(provider.name for provider in router.providers)
    )
    if "local" in providers:
        print(f"[INFO] Local LLM endpoint: {ollama_url} (model {ollama_model})")

    # Smart Home Client
    ha_token = (
        (config.smarthome.ha_token if config else "")
        or os.environ.get("HASS_TOKEN", "")
        or os.environ.get("HOMEASSISTANT_TOKEN", "")
    )
    ha_url = (config.smarthome.ha_url if config else "") or os.environ.get(
        "HASS_URL", "http://localhost:8123"
    )
    if config and config.smarthome.provider == "homeassistant" and ha_token:
        sh_client = HomeAssistantClient(base_url=ha_url, token=ha_token)
    elif (
        config
        and config.smarthome.provider == "tuya_ir"
        and config.smarthome.tuya_device_id
        and config.smarthome.tuya_local_key
    ):
        codes_path = (
            Path(config.smarthome.tuya_codes_path)
            if config.smarthome.tuya_codes_path
            else Path(db.db_path).parent / "tuya_ir_codes.json"
        )
        sh_client = TuyaIRClient(
            device_id=config.smarthome.tuya_device_id,
            local_key=config.smarthome.tuya_local_key,
            ip=config.smarthome.tuya_ip or "Auto",
            version=config.smarthome.tuya_version,
            codes_path=codes_path,
        )
    else:
        if config and config.smarthome.provider == "mqtt":
            logging.getLogger(__name__).warning(
                "MQTT smart home provider is not implemented; configure Home Assistant or Tuya IR instead"
            )
        sh_client = UnconfiguredSmartHomeClient()
    sh_manager = SmartHomeManager(client=sh_client, db=db)

    # Spotify Soloist + optional Web API Client
    soloist_api_key = (
        config.spotify.soloist_api_key if config else ""
    ) or os.environ.get("SPOTIFY_SOLOIST_API_KEY", "")
    spotify_cid = (config.spotify.client_id if config else "") or os.environ.get(
        "SPOTIFY_CLIENT_ID", ""
    )
    spotify_secret = (config.spotify.client_secret if config else "") or os.environ.get(
        "SPOTIFY_CLIENT_SECRET", ""
    )
    spotify_refresh = (
        config.spotify.refresh_token if config else ""
    ) or os.environ.get("SPOTIFY_REFRESH_TOKEN", "")
    spotify_device = config.effective_spotify_device_name if config else "Victoria"
    soloist_ws_url = (
        config.spotify.soloist_ws_url if config else ""
    ) or "ws://127.0.0.1:9455"

    web_client: SpotifyWebClient | None = None
    if spotify_cid and spotify_refresh:
        web_client = SpotifyWebClient(
            client_id=spotify_cid,
            client_secret=spotify_secret,
            refresh_token=spotify_refresh,
            device_name=spotify_device,
        )

    if soloist_api_key:
        sp_client = SoloistClient(
            ws_url=soloist_ws_url,
            device_name=spotify_device,
            web_client=web_client,
        )
    elif web_client is not None:
        sp_client = web_client
    else:
        sp_client = UnconfiguredSpotifyClient()

    return router, sh_manager, sp_client


def reload_engine_providers(engine: AssistantEngine, config: AppConfig) -> None:
    router, sh_manager, sp_client = build_providers_for_engine(config, engine.db)
    engine.system_prompt = (
        config.brain.system_prompt if config else ""
    ) or DEFAULT_SYSTEM_PROMPT
    engine.update_providers(
        router=router,
        smarthome_manager=sh_manager,
        spotify_client=sp_client,
    )


def build_engine(
    db_path: str = "victoria.db", config: AppConfig | None = None
) -> AssistantEngine:
    db = AssistantDB(db_path=db_path)

    # Configure i18n subsystem
    lang = os.environ.get("VICTORIA_LANGUAGE") or (
        config.i18n.default_language if config and hasattr(config, "i18n") else "vi"
    )
    custom_locales = (
        config.i18n.custom_locales_dir if config and hasattr(config, "i18n") else None
    )
    get_i18n(custom_locales_dir=custom_locales or None, default_lang=lang)

    # Pre-seed user name from config if provided and not yet stored
    if config and config.user.name and not db.get_setting("user_name"):
        db.set_setting("user_name", config.user.name)

    router, sh_manager, sp_client = build_providers_for_engine(config, db)

    return AssistantEngine(
        db=db,
        router=router,
        smarthome_manager=sh_manager,
        spotify_client=sp_client,
        weather_config=config.weather if config else None,
        system_prompt=(config.brain.system_prompt if config else "")
        or DEFAULT_SYSTEM_PROMPT,
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Victoria Brain Assistant Service")
    parser.add_argument(
        "--config", default=None, help="Path to victoria.toml configuration file"
    )
    parser.add_argument(
        "--lang",
        "--language",
        dest="language",
        default=None,
        help="System language override (e.g. vi, en, ja)",
    )
    parser.add_argument(
        "--allow-root",
        action="store_true",
        default=False,
        help="Allow running as root (not recommended)",
    )

    sub_common = argparse.ArgumentParser(add_help=False)
    sub_common.add_argument(
        "--config",
        default=argparse.SUPPRESS,
        help="Path to victoria.toml configuration file",
    )
    sub_common.add_argument(
        "--lang",
        "--language",
        dest="language",
        default=argparse.SUPPRESS,
        help="System language override (e.g. vi, en, ja)",
    )
    sub_common.add_argument(
        "--allow-root",
        action="store_true",
        default=argparse.SUPPRESS,
        help="Allow running as root (not recommended)",
    )

    subparsers = parser.add_subparsers(dest="command")

    # Interactive REPL
    subparsers.add_parser(
        "repl", parents=[sub_common], help="Start interactive CLI conversation"
    )

    # Connect to Rust Daemon
    daemon_parser = subparsers.add_parser(
        "connect", parents=[sub_common], help="Connect to running audio daemon"
    )
    daemon_parser.add_argument("--host", default=None, help="Daemon host address")
    daemon_parser.add_argument("--port", type=int, default=None, help="Daemon port")

    # Speech / Voice testing
    voice_parser = subparsers.add_parser(
        "voice", parents=[sub_common], help="Test offline STT and TTS pipeline"
    )
    voice_parser.add_argument("--wav", help="Path to input WAV file to transcribe")
    voice_parser.add_argument("--say", help="Synthesize and speak provided text")
    voice_parser.add_argument(
        "--query", help="Process text query with TTS audio output"
    )
    return parser


def log_speech_stack(config: AppConfig, stt, tts) -> None:
    """Report which offline engines are really usable."""
    stt_ok = getattr(stt, "is_available", lambda: True)()
    tts_ok = getattr(tts, "is_available", lambda: True)()
    print(
        f"[INFO] Speech: STT={stt.name} ({'ready' if stt_ok else 'unavailable'}), "
        f"TTS={tts.name} ({'ready' if tts_ok else 'unavailable'})"
    )
    if not stt_ok:
        model = config.speech.stt_model_path or "tiny"
        print(
            f"[ERROR] Speech-to-text is unavailable for model '{model}'. "
            "Install faster-whisper and a local model, or run scripts/speech_bundle.sh "
            "and rebuild the image."
        )
    if not tts_ok:
        print(
            "[ERROR] Text-to-speech is unavailable. Install piper-tts with a voice "
            "model under /opt/victoria/models/piper, or install espeak-ng."
        )
    wake = config.wake
    if wake.enabled and wake.engine == "openwakeword" and not wake.model_path:
        print(
            "[WARN] Wake engine is openwakeword but no model_path is set; "
            "falling back to the transcript phrase gate."
        )
    elif wake.enabled and wake.engine == "phrase":
        print(f"[INFO] Wake phrase gate: '{wake.phrase}'")


def main() -> None:
    parser = build_parser()
    args = parser.parse_args()

    # Without a handler Python drops everything below WARNING, so the wake
    # gate and transcription logs never reached the journal.
    logging.basicConfig(
        level=logging.INFO,
        format="[%(levelname)s] %(message)s",
        stream=sys.stdout,
    )

    if hasattr(os, "geteuid") and os.geteuid() == 0 and not args.allow_root:
        sys.stderr.write(
            "[ERROR] Refusing to run as root. Run as user victoria or pass --allow-root.\n"
        )
        sys.exit(1)
    config = AppConfig.find_and_load(args.config)
    if args.language:
        config.i18n.default_language = args.language
        config.speech.language = args.language

    engine = build_engine(db_path=config.brain.db_path, config=config)
    stt = create_stt_engine(
        engine_name=config.speech.stt_engine,
        model_path=config.speech.stt_model_path,
        language=config.speech.language,
        google_api_key=config.speech.google_cloud_api_key,
        groq_api_key=config.providers.groq.api_key,
        openai_api_key=config.providers.openai.api_key,
    )
    tts = create_tts_engine(
        engine_name=config.speech.tts_engine,
        model_path=config.speech.tts_model_path,
        language=config.speech.language,
        google_api_key=config.speech.google_cloud_api_key,
    )
    optimize_runtime_gc()

    if args.command == "voice":
        log_speech_stack(config, stt, tts)
        if args.say:
            print(f"Synthesizing: '{args.say}'...")
            success = tts.speak(args.say)
            print("Playback finished." if success else "Playback failed.")
        elif args.wav:
            print(f"Transcribing '{args.wav}'...")
            text = stt.transcribe_file(args.wav)
            print(f"STT Result: '{text}'")
            if text:
                res = engine.process_query(text)
                print(f"Assistant [{res.source}] > {res.response}")
                tts.speak(res.response)
        elif args.query:
            res = engine.process_query(args.query)
            print(f"Assistant [{res.source}] > {res.response}")
            tts.speak(res.response)
        else:
            print("Interactive Voice Testing Mode (type text to hear spoken answer):")
            while True:
                try:
                    q = input("\nVoice In > ").strip()
                    if not q or q.lower() in ("exit", "quit"):
                        break
                    res = engine.process_query(q)
                    print(f"Assistant [{res.source}] > {res.response}")
                    tts.speak(res.response)
                except (KeyboardInterrupt, EOFError):
                    break

    elif args.command == "repl" or args.command is None:
        print("Victoria Brain Interactive REPL (type 'exit' to quit)")
        session_id = "cli_session"
        while True:
            try:
                query = input("\nUser > ").strip()
                if not query:
                    continue
                if query.lower() in ("exit", "quit"):
                    break
                res = engine.process_query(query, session_id=session_id)
                print(f"Assistant [{res.source}] > {res.response}")
            except (KeyboardInterrupt, EOFError):
                break
    elif args.command == "connect":
        host = args.host or config.daemon.host
        port = args.port or config.daemon.port
        log_speech_stack(config, stt, tts)
        # Load the voice while the daemon handshake happens, so the first
        # spoken reply does not pay for it.
        threading.Thread(target=tts.prewarm, daemon=True).start()
        print(f"Connecting to audio daemon at {host}:{port}...")
        client = DaemonClient(
            engine=engine,
            host=host,
            port=port,
            tts_engine=tts,
            stt_engine=stt,
            config=config,
        )

        client.start()
        try:
            while (
                client._running
                and client._thread is not None
                and client._thread.is_alive()
            ):
                time.sleep(1)
        except KeyboardInterrupt:
            client.stop()
            return
        if not client._running:
            sys.exit(1)


if __name__ == "__main__":
    main()
