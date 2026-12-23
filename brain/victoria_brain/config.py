#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import os
import urllib.parse
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional

try:
    import tomllib
except ImportError:
    try:
        import tomli as tomllib  # type: ignore
    except ImportError:
        tomllib = None  # type: ignore

VALID_LLM_PROVIDERS = frozenset({"gemini", "openai", "groq", "local"})
DEFAULT_GEMINI_MODEL = "gemini-flash-latest"

_LLM_STRING_FIELDS = (
    "llm_provider",
    "gemini_api_key",
    "gemini_model",
    "openai_api_key",
    "openai_base_url",
    "openai_model",
    "groq_api_key",
    "groq_model",
    "ollama_endpoint",
    "ollama_model",
    "ollama_api_key",
    "google_client_id",
    "google_client_secret",
)

_LLM_URL_FIELDS = ("openai_base_url", "ollama_endpoint")


def normalize_provider_name(value: Any) -> str:
    if not isinstance(value, str):
        return ""
    norm = value.strip().lower()
    if norm == "ollama":
        norm = "local"
    return norm if norm in VALID_LLM_PROVIDERS else ""


def _is_valid_http_url(value: str) -> bool:
    if "\r" in value or "\n" in value:
        return False
    parsed = urllib.parse.urlparse(value)
    return parsed.scheme in ("http", "https") and bool(parsed.netloc)


def validate_llm_update(update: Dict[str, Any]) -> None:
    for field_name in _LLM_STRING_FIELDS:
        if field_name not in update or update[field_name] is None:
            continue
        val = update[field_name]
        if not isinstance(val, str):
            raise ValueError(f"{field_name} must be a string")
        if "\r" in val or "\n" in val:
            raise ValueError(f"{field_name} must not contain newline characters")

    if "llm_provider" in update and update["llm_provider"] is not None:
        raw_provider = update["llm_provider"].strip()
        if raw_provider and not normalize_provider_name(raw_provider):
            raise ValueError(f"Unsupported LLM provider: {raw_provider}")

    for url_field in _LLM_URL_FIELDS:
        if url_field not in update or update[url_field] is None:
            continue
        raw_url = update[url_field].strip()
        if raw_url and not _is_valid_http_url(raw_url):
            raise ValueError(f"{url_field} must be a valid http:// or https:// URL")

    if "system_prompt" in update and update["system_prompt"] is not None:
        if not isinstance(update["system_prompt"], str):
            raise ValueError("system_prompt must be a string")


DEFAULT_DEVICE_HINTS = [
    "usb-audio",
    "usb",
    "respeaker",
    "seeed",
    "jabra",
    "emeet",
    "luna",
    "ac108",
    "wm8960",
]


def _safe_float(value: Any, default: float) -> float:
    try:
        return float(value)
    except (TypeError, ValueError):
        return default


def _safe_nonnegative_int(value: Any, default: int) -> int:
    try:
        parsed = int(value)
    except (TypeError, ValueError):
        return default
    return parsed if parsed >= 0 else default


def _safe_bool(value: Any, default: bool) -> bool:
    return value if isinstance(value, bool) else default


def _parse_port(value: Any, default: int = 8080) -> int:
    if isinstance(value, bool):
        return default
    try:
        port = int(value or default)
        return port if 1 <= port <= 65535 else default
    except (TypeError, ValueError):
        return default


def _toml_string(value: Any) -> str:
    escaped = []
    for char in str(value):
        if char == "\\":
            escaped.append("\\\\")
        elif char == '"':
            escaped.append('\\"')
        elif char == "\n":
            escaped.append("\\n")
        elif char == "\r":
            escaped.append("\\r")
        elif char == "\t":
            escaped.append("\\t")
        elif ord(char) < 0x20 or ord(char) == 0x7F:
            escaped.append(f"\\u{ord(char):04X}")
        else:
            escaped.append(char)
    return '"' + "".join(escaped) + '"'


@dataclass
class DaemonConfig:
    host: str = "127.0.0.1"
    port: int = 48123
    auth_token: str = ""


@dataclass
class AudioConfig:
    capture_device: str = "auto"
    playback_device: str = "auto"
    sample_rate: int = 16000
    channels: int = 1
    energy_threshold: float = 450.0
    silence_frames: int = 45
    device_hints: List[str] = field(default_factory=lambda: list(DEFAULT_DEVICE_HINTS))
    pulse_interval: int = 200
    preroll_frames: int = 3
    min_speech_frames: int = 2
    max_utterance_frames: int = 350
    hysteresis_ratio: float = 0.6
    preamble_ms: int = 300
    adaptive_noise: bool = True


DEFAULT_DEVICE_NAME = "Victoria"


@dataclass
class DeviceConfig:
    name: str = DEFAULT_DEVICE_NAME


@dataclass
class UserConfig:
    name: str = ""


@dataclass
class BrainConfig:
    db_path: str = "victoria.db"
    default_provider: str = "gemini"
    system_prompt: str = ""


@dataclass
class ProviderConfig:
    api_key: str = ""
    base_url: str = ""
    model: str = ""
    max_tokens: int = 0


@dataclass
class ProvidersConfig:
    gemini: ProviderConfig = field(
        default_factory=lambda: ProviderConfig(model=DEFAULT_GEMINI_MODEL)
    )
    openai: ProviderConfig = field(
        default_factory=lambda: ProviderConfig(
            base_url="https://api.openai.com/v1", model="gpt-4o-mini"
        )
    )
    groq: ProviderConfig = field(
        default_factory=lambda: ProviderConfig(
            base_url="https://api.groq.com/openai/v1",
            model="llama-3.3-70b-versatile",
        )
    )
    ollama: ProviderConfig = field(
        default_factory=lambda: ProviderConfig(
            base_url="http://localhost:11434/v1",
            model="qwen2.5:0.5b",
            max_tokens=128,
        )
    )


@dataclass
class GuiConfig:
    dimensions: str = "480,480"
    orientation: int = 0


@dataclass
class WeatherConfig:
    latitude: float = 21.0285
    longitude: float = 105.8542
    units: str = "metric"


@dataclass
class DisplayConfig:
    dim_after_seconds: int = 60
    blank_after_seconds: int = 180
    wake_on_voice: bool = True
    display_dpi: int = 0
    display_scale: float = 1.0
    font_scale: float = 1.0


@dataclass
class WakeConfig:
    enabled: bool = False
    engine: str = "openwakeword"
    model_path: str = ""
    threshold: float = 0.5
    phrase: str = "hey victoria"


@dataclass
class GoogleAuthConfig:
    client_id: str = ""
    client_secret: str = ""
    refresh_token: str = ""


@dataclass
class SpeechConfig:
    stt_engine: str = "faster_whisper"
    stt_model_path: str = ""
    tts_engine: str = "piper"
    tts_model_path: str = ""
    language: str = "vi"
    google_cloud_api_key: str = ""


@dataclass
class SmartHomeConfig:
    provider: str = "homeassistant"  # "homeassistant" or "tuya_ir"
    ha_url: str = "http://localhost:8123"
    ha_token: str = ""
    tuya_device_id: str = ""
    tuya_ip: str = "Auto"
    tuya_local_key: str = ""
    tuya_version: float = 3.3
    tuya_codes_path: str = ""


@dataclass
class SpotifyConfig:
    soloist_api_key: str = ""
    client_id: str = ""
    client_secret: str = ""
    refresh_token: str = ""
    device_name: str = ""
    soloist_ws_url: str = "ws://127.0.0.1:9455"


@dataclass
class I18nConfig:
    default_language: str = "vi"
    custom_locales_dir: str = ""


@dataclass
class WebHostConfig:
    enabled: bool = False
    port: int = 8080
    root_dir: str = "/srv/victoria/www"
    sftp_enabled: bool = False
    developer_ssh_enabled: bool = False
    ssh_public_key: str = ""


@dataclass
class NasConfig:
    enabled: bool = False
    share_name: str = "victoria"
    mount_path: str = "/srv/victoria/nas"
    read_only: bool = False
    guest_ok: bool = False
    username: str = "victoria"
    password: str = ""


@dataclass
class KodiConfig:
    enabled: bool = False


def _parse_bool(value: Any, default: bool = False) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float)):
        return bool(value)
    if isinstance(value, str):
        norm = value.strip().lower()
        if norm in {"true", "1", "yes", "on"}:
            return True
        if norm in {"false", "0", "no", "off", ""}:
            return False
    return default


@dataclass
class AppConfig:
    daemon: DaemonConfig = field(default_factory=DaemonConfig)
    audio: AudioConfig = field(default_factory=AudioConfig)
    device: DeviceConfig = field(default_factory=DeviceConfig)
    user: UserConfig = field(default_factory=UserConfig)
    brain: BrainConfig = field(default_factory=BrainConfig)
    providers: ProvidersConfig = field(default_factory=ProvidersConfig)
    google: GoogleAuthConfig = field(default_factory=GoogleAuthConfig)
    gui: GuiConfig = field(default_factory=GuiConfig)
    display: DisplayConfig = field(default_factory=DisplayConfig)
    wake: WakeConfig = field(default_factory=WakeConfig)
    weather: WeatherConfig = field(default_factory=WeatherConfig)
    speech: SpeechConfig = field(default_factory=SpeechConfig)
    smarthome: SmartHomeConfig = field(default_factory=SmartHomeConfig)
    spotify: SpotifyConfig = field(default_factory=SpotifyConfig)
    i18n: I18nConfig = field(default_factory=I18nConfig)
    webhost: WebHostConfig = field(default_factory=WebHostConfig)
    nas: NasConfig = field(default_factory=NasConfig)
    kodi: KodiConfig = field(default_factory=KodiConfig)
    loaded_path: Optional[str] = None

    @property
    def effective_spotify_device_name(self) -> str:
        override = (self.spotify.device_name or "").strip()
        if override:
            return override
        return (self.device.name or "").strip() or DEFAULT_DEVICE_NAME

    @classmethod
    def find_and_load(cls, explicit_path: Optional[str] = None) -> "AppConfig":
        if explicit_path:
            p = Path(explicit_path)
            if p.is_file():
                cfg = cls.from_file(p)
                cfg.loaded_path = str(p)
                return cfg

        candidates = [
            Path("victoria.toml"),
            Path.home() / ".config" / "victoria" / "victoria.toml",
            Path("/etc/victoria/victoria.toml"),
        ]

        for candidate in candidates:
            if candidate.is_file():
                cfg = cls.from_file(candidate)
                cfg.loaded_path = str(candidate)
                return cfg

        return cls()

    @classmethod
    def from_file(cls, path: Path) -> "AppConfig":
        if tomllib is None:
            return cls()

        with open(path, "rb") as f:
            data = tomllib.load(f)

        cfg = cls.from_dict(data)
        cfg.loaded_path = str(path)
        return cfg

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "AppConfig":
        daemon_data = data.get("daemon", {})
        audio_data = data.get("audio", {})
        device_data = data.get("device", {})
        user_data = data.get("user", {})
        brain_data = data.get("brain", {})
        providers_data = data.get("providers", {})
        google_data = data.get("google", {})
        gui_data = data.get("gui", {})
        display_data = data.get("display", {})
        wake_data = data.get("wake", {})
        weather_data = data.get("weather", {})
        speech_data = data.get("speech", {})
        smarthome_data = data.get("smarthome", {})
        spotify_data = data.get("spotify", {})
        i18n_data = data.get("i18n", {})

        gemini_data = providers_data.get("gemini", {})
        openai_data = providers_data.get("openai", {})
        groq_data = providers_data.get("groq", {})
        ollama_data = providers_data.get("ollama", {})

        default_lang = (
            i18n_data.get("default_language")
            or os.environ.get("VICTORIA_LANGUAGE")
            or speech_data.get("language")
            or "vi"
        )
        # Speech recognition/synthesis has its own language; only fall back to
        # the UI language when it is not configured explicitly.
        speech_lang = (
            speech_data.get("language")
            or os.environ.get("VICTORIA_LANGUAGE")
            or default_lang
        )

        weather_units = str(weather_data.get("units", "metric")).lower()
        if weather_units not in ("metric", "imperial"):
            weather_units = "metric"

        wake_on_voice = display_data.get("wake_on_voice", True)
        if not isinstance(wake_on_voice, bool):
            wake_on_voice = True

        wake_enabled = wake_data.get("enabled", False)
        if not isinstance(wake_enabled, bool):
            wake_enabled = False
        wake_engine = str(wake_data.get("engine", "openwakeword")).strip().lower()
        if wake_engine not in (
            "sherpa",
            "sherpa_onnx",
            "openwakeword",
            "phrase",
            "auto",
        ):
            wake_engine = "openwakeword"
        wake_threshold = _safe_float(wake_data.get("threshold"), 0.5)
        if not 0.0 < wake_threshold <= 1.0:
            wake_threshold = 0.5
        wake_phrase = str(wake_data.get("phrase", "hey victoria")).strip()

        return cls(
            daemon=DaemonConfig(
                host=daemon_data.get("host", "127.0.0.1"),
                port=daemon_data.get("port", 48123),
                auth_token=daemon_data.get(
                    "auth_token", os.environ.get("VICTORIA_AUTH_TOKEN", "")
                ),
            ),
            audio=AudioConfig(
                capture_device=audio_data.get("capture_device", "auto"),
                playback_device=audio_data.get("playback_device", "auto"),
                sample_rate=audio_data.get("sample_rate", 16000),
                channels=audio_data.get("channels", 1),
                energy_threshold=float(audio_data.get("energy_threshold", 450.0)),
                silence_frames=audio_data.get("silence_frames", 45),
                device_hints=audio_data.get("device_hints", list(DEFAULT_DEVICE_HINTS)),
                pulse_interval=_safe_nonnegative_int(
                    audio_data.get("pulse_interval"), 200
                ),
                preroll_frames=_safe_nonnegative_int(
                    audio_data.get("preroll_frames"), 3
                ),
                min_speech_frames=_safe_nonnegative_int(
                    audio_data.get("min_speech_frames"), 2
                ),
                max_utterance_frames=_safe_nonnegative_int(
                    audio_data.get("max_utterance_frames"), 350
                ),
                hysteresis_ratio=_safe_float(audio_data.get("hysteresis_ratio"), 0.6),
                preamble_ms=_safe_nonnegative_int(audio_data.get("preamble_ms"), 300),
                adaptive_noise=_safe_bool(audio_data.get("adaptive_noise"), True),
            ),
            device=DeviceConfig(
                name=str(device_data.get("name", "") or "").strip()
                or DEFAULT_DEVICE_NAME,
            ),
            user=UserConfig(
                name=user_data.get("name", ""),
            ),
            brain=BrainConfig(
                db_path=brain_data.get("db_path", "victoria.db"),
                default_provider=(
                    normalize_provider_name(
                        brain_data.get("default_provider", "gemini")
                    )
                    or "gemini"
                ),
                system_prompt=str(brain_data.get("system_prompt", "")).strip(),
            ),
            providers=ProvidersConfig(
                gemini=ProviderConfig(
                    api_key=str(gemini_data.get("api_key", "")).strip(),
                    model=str(
                        gemini_data.get("model", DEFAULT_GEMINI_MODEL)
                        or DEFAULT_GEMINI_MODEL
                    ).strip(),
                    max_tokens=_safe_nonnegative_int(gemini_data.get("max_tokens"), 0),
                ),
                openai=ProviderConfig(
                    api_key=openai_data.get("api_key", ""),
                    base_url=openai_data.get("base_url", "https://api.openai.com/v1"),
                    model=openai_data.get("model", "gpt-4o-mini"),
                    max_tokens=_safe_nonnegative_int(openai_data.get("max_tokens"), 0),
                ),
                groq=ProviderConfig(
                    api_key=groq_data.get("api_key", ""),
                    base_url=groq_data.get(
                        "base_url", "https://api.groq.com/openai/v1"
                    ),
                    model=groq_data.get("model", "llama-3.3-70b-versatile"),
                    max_tokens=_safe_nonnegative_int(groq_data.get("max_tokens"), 0),
                ),
                ollama=ProviderConfig(
                    api_key=ollama_data.get("api_key", ""),
                    base_url=ollama_data.get("base_url", "http://localhost:11434/v1"),
                    model=ollama_data.get("model", "qwen2.5:0.5b"),
                    max_tokens=_safe_nonnegative_int(
                        ollama_data.get("max_tokens"), 128
                    ),
                ),
            ),
            google=GoogleAuthConfig(
                client_id=str(google_data.get("client_id", "")).strip(),
                client_secret=str(google_data.get("client_secret", "")).strip(),
                refresh_token=str(google_data.get("refresh_token", "")).strip(),
            ),
            gui=GuiConfig(
                dimensions=gui_data.get("dimensions", "480,480"),
                orientation=gui_data.get("orientation", 0),
            ),
            display=DisplayConfig(
                dim_after_seconds=_safe_nonnegative_int(
                    display_data.get("dim_after_seconds"), 60
                ),
                blank_after_seconds=_safe_nonnegative_int(
                    display_data.get("blank_after_seconds"), 180
                ),
                wake_on_voice=wake_on_voice,
                display_dpi=_safe_nonnegative_int(display_data.get("display_dpi"), 0),
                display_scale=max(
                    0.75,
                    min(1.6, _safe_float(display_data.get("display_scale"), 1.0)),
                ),
                font_scale=max(
                    0.75,
                    min(1.6, _safe_float(display_data.get("font_scale"), 1.0)),
                ),
            ),
            wake=WakeConfig(
                enabled=wake_enabled,
                engine=wake_engine,
                model_path=str(wake_data.get("model_path", "")).strip(),
                threshold=wake_threshold,
                phrase=wake_phrase,
            ),
            weather=WeatherConfig(
                latitude=_safe_float(weather_data.get("latitude"), 21.0285),
                longitude=_safe_float(weather_data.get("longitude"), 105.8542),
                units=weather_units,
            ),
            speech=SpeechConfig(
                stt_engine=speech_data.get("stt_engine", "faster_whisper"),
                stt_model_path=speech_data.get("stt_model_path", ""),
                tts_engine=speech_data.get("tts_engine", "piper"),
                tts_model_path=speech_data.get("tts_model_path", ""),
                language=speech_lang,
                google_cloud_api_key=str(
                    speech_data.get("google_cloud_api_key", "") or ""
                ).strip(),
            ),
            smarthome=SmartHomeConfig(
                provider=smarthome_data.get("provider", "homeassistant"),
                ha_url=smarthome_data.get("ha_url", "http://localhost:8123"),
                ha_token=smarthome_data.get("ha_token", ""),
                tuya_device_id=str(
                    smarthome_data.get("tuya_device_id", "") or ""
                ).strip(),
                tuya_ip=str(smarthome_data.get("tuya_ip", "Auto") or "Auto").strip(),
                tuya_local_key=str(
                    smarthome_data.get("tuya_local_key", "") or ""
                ).strip(),
                tuya_version=_safe_float(smarthome_data.get("tuya_version"), 3.3),
                tuya_codes_path=str(
                    smarthome_data.get("tuya_codes_path", "") or ""
                ).strip(),
            ),
            spotify=SpotifyConfig(
                soloist_api_key=spotify_data.get("soloist_api_key", ""),
                client_id=spotify_data.get("client_id", ""),
                client_secret=spotify_data.get("client_secret", ""),
                refresh_token=spotify_data.get("refresh_token", ""),
                device_name=(
                    ""
                    if str(spotify_data.get("device_name", "") or "").strip()
                    == "Victoria Speaker"
                    else str(spotify_data.get("device_name", "") or "").strip()
                ),
                soloist_ws_url=spotify_data.get(
                    "soloist_ws_url", "ws://127.0.0.1:9455"
                ),
            ),
            i18n=I18nConfig(
                default_language=default_lang,
                custom_locales_dir=i18n_data.get("custom_locales_dir", ""),
            ),
            webhost=WebHostConfig(
                enabled=bool(data.get("webhost", {}).get("enabled", False)),
                port=_parse_port(data.get("webhost", {}).get("port", 8080)),
                root_dir=str(
                    data.get("webhost", {}).get("root_dir", "/srv/victoria/www")
                    or "/srv/victoria/www"
                ),
                sftp_enabled=bool(data.get("webhost", {}).get("sftp_enabled", False)),
                developer_ssh_enabled=bool(
                    data.get("webhost", {}).get("developer_ssh_enabled", False)
                ),
                ssh_public_key=str(
                    data.get("webhost", {}).get("ssh_public_key", "")
                ).strip(),
            ),
            nas=NasConfig(
                enabled=bool(data.get("nas", {}).get("enabled", False)),
                share_name=str(
                    data.get("nas", {}).get("share_name", "victoria") or "victoria"
                ).strip(),
                mount_path=str(
                    data.get("nas", {}).get("mount_path", "/srv/victoria/nas")
                    or "/srv/victoria/nas"
                ).strip(),
                read_only=bool(data.get("nas", {}).get("read_only", False)),
                guest_ok=bool(data.get("nas", {}).get("guest_ok", False)),
                username=str(
                    data.get("nas", {}).get("username", "victoria") or "victoria"
                ).strip(),
                password=str(data.get("nas", {}).get("password", "")),
            ),
            kodi=KodiConfig(
                enabled=bool(data.get("kodi", {}).get("enabled", False)),
            ),
        )

    def apply_update(self, update: Dict[str, Any]) -> None:
        validate_llm_update(update)
        if (
            "audio_playback_device" in update
            and update["audio_playback_device"] is not None
        ):
            self.audio.playback_device = (
                str(update["audio_playback_device"]).strip() or "auto"
            )
        if "display_dpi" in update and update["display_dpi"] is not None:
            dpi = _safe_nonnegative_int(update["display_dpi"], 0)
            if dpi == 0 or 120 <= dpi <= 640:
                self.display.display_dpi = dpi
        if "display_scale" in update and update["display_scale"] is not None:
            self.display.display_scale = max(
                0.75, min(1.6, _safe_float(update["display_scale"], 1.0))
            )
        if "font_scale" in update and update["font_scale"] is not None:
            self.display.font_scale = max(
                0.75, min(1.6, _safe_float(update["font_scale"], 1.0))
            )
        if "dim_after_seconds" in update and update["dim_after_seconds"] is not None:
            self.display.dim_after_seconds = _safe_nonnegative_int(
                update["dim_after_seconds"], self.display.dim_after_seconds
            )
        if (
            "blank_after_seconds" in update
            and update["blank_after_seconds"] is not None
        ):
            self.display.blank_after_seconds = _safe_nonnegative_int(
                update["blank_after_seconds"], self.display.blank_after_seconds
            )
        if "device_name" in update and update["device_name"] is not None:
            prev_device_name = self.device.name
            new_device_name = str(update["device_name"]).strip()
            if new_device_name:
                self.device.name = new_device_name
                if self.spotify.device_name in (
                    "",
                    prev_device_name,
                    "Victoria Speaker",
                ):
                    self.spotify.device_name = ""
        if "user_name" in update and update["user_name"] is not None:
            self.user.name = str(update["user_name"]).strip()
        if "wake_phrase" in update and update["wake_phrase"]:
            self.wake.phrase = str(update["wake_phrase"]).strip()
        if (
            "language" in update
            and isinstance(update["language"], str)
            and update["language"].strip()
        ):
            self.i18n.default_language = update["language"].strip()
            self.speech.language = update["language"].strip()
        if "stt_engine" in update and isinstance(update["stt_engine"], str):
            val = update["stt_engine"].strip().lower()
            if val in ("auto", "google", "groq", "openai", "faster_whisper"):
                self.speech.stt_engine = val
        if "tts_engine" in update and isinstance(update["tts_engine"], str):
            val = update["tts_engine"].strip().lower()
            if val in ("auto", "google", "piper", "espeak", "pyttsx3"):
                self.speech.tts_engine = val
        if (
            "google_cloud_api_key" in update
            and update["google_cloud_api_key"] is not None
        ):
            self.speech.google_cloud_api_key = str(
                update["google_cloud_api_key"]
            ).strip()
        if "llm_provider" in update and update["llm_provider"]:
            normalized_provider = normalize_provider_name(update["llm_provider"])
            if normalized_provider:
                self.brain.default_provider = normalized_provider
        if "system_prompt" in update and update["system_prompt"] is not None:
            self.brain.system_prompt = update["system_prompt"].strip()
        if "gemini_api_key" in update and update["gemini_api_key"] is not None:
            self.providers.gemini.api_key = update["gemini_api_key"].strip()
        if "gemini_model" in update and update["gemini_model"]:
            gemini_model = update["gemini_model"].strip()
            if gemini_model:
                self.providers.gemini.model = gemini_model
        if "openai_api_key" in update and update["openai_api_key"] is not None:
            self.providers.openai.api_key = update["openai_api_key"].strip()
        if "openai_base_url" in update and update["openai_base_url"]:
            openai_base_url = update["openai_base_url"].strip()
            if openai_base_url:
                self.providers.openai.base_url = openai_base_url
        if "openai_model" in update and update["openai_model"]:
            openai_model = update["openai_model"].strip()
            if openai_model:
                self.providers.openai.model = openai_model
        if "groq_api_key" in update and update["groq_api_key"] is not None:
            self.providers.groq.api_key = update["groq_api_key"].strip()
        if "groq_model" in update and update["groq_model"]:
            groq_model = update["groq_model"].strip()
            if groq_model:
                self.providers.groq.model = groq_model
        if "google_client_id" in update and update["google_client_id"] is not None:
            self.google.client_id = update["google_client_id"].strip()
        if (
            "google_client_secret" in update
            and update["google_client_secret"] is not None
        ):
            self.google.client_secret = update["google_client_secret"].strip()
        if "ollama_endpoint" in update and update["ollama_endpoint"]:
            ollama_endpoint = update["ollama_endpoint"].strip()
            if ollama_endpoint:
                self.providers.ollama.base_url = ollama_endpoint
        if "ollama_model" in update and update["ollama_model"]:
            ollama_model = update["ollama_model"].strip()
            if ollama_model:
                self.providers.ollama.model = ollama_model
        if "ollama_api_key" in update and update["ollama_api_key"] is not None:
            self.providers.ollama.api_key = update["ollama_api_key"].strip()
        if "smarthome_provider" in update and update["smarthome_provider"]:
            self.smarthome.provider = str(update["smarthome_provider"]).strip().lower()
        if "ha_url" in update and update["ha_url"]:
            self.smarthome.ha_url = update["ha_url"]
        if "ha_token" in update and update["ha_token"] is not None:
            self.smarthome.ha_token = update["ha_token"]
        if "tuya_device_id" in update and update["tuya_device_id"] is not None:
            self.smarthome.tuya_device_id = str(update["tuya_device_id"]).strip()
        if "tuya_ip" in update and update["tuya_ip"] is not None:
            self.smarthome.tuya_ip = str(update["tuya_ip"]).strip() or "Auto"
        if "tuya_local_key" in update and update["tuya_local_key"] is not None:
            self.smarthome.tuya_local_key = str(update["tuya_local_key"]).strip()
        if "tuya_version" in update and update["tuya_version"] is not None:
            ver = _safe_float(update["tuya_version"], 3.3)
            if 3.1 <= ver <= 3.6:
                self.smarthome.tuya_version = ver
        if "tuya_codes_path" in update and update["tuya_codes_path"] is not None:
            self.smarthome.tuya_codes_path = str(update["tuya_codes_path"]).strip()
        if "auth_token" in update and update["auth_token"] is not None:
            self.daemon.auth_token = update["auth_token"]
        if (
            "spotify_soloist_api_key" in update
            and update["spotify_soloist_api_key"] is not None
        ):
            self.spotify.soloist_api_key = update["spotify_soloist_api_key"]
        if "spotify_client_id" in update and update["spotify_client_id"] is not None:
            self.spotify.client_id = str(update["spotify_client_id"]).strip()
        if (
            "spotify_client_secret" in update
            and update["spotify_client_secret"] is not None
        ):
            self.spotify.client_secret = str(update["spotify_client_secret"]).strip()
        if (
            "spotify_refresh_token" in update
            and update["spotify_refresh_token"] is not None
        ):
            self.spotify.refresh_token = str(update["spotify_refresh_token"]).strip()
        if "webhost_enabled" in update and update["webhost_enabled"] is not None:
            self.webhost.enabled = _parse_bool(
                update["webhost_enabled"], self.webhost.enabled
            )
        if "webhost_port" in update and update["webhost_port"] is not None:
            port_val = _safe_nonnegative_int(update["webhost_port"], self.webhost.port)
            if 1024 <= port_val <= 65535:
                self.webhost.port = port_val
        if (
            "webhost_sftp_enabled" in update
            and update["webhost_sftp_enabled"] is not None
        ):
            self.webhost.sftp_enabled = _parse_bool(
                update["webhost_sftp_enabled"], self.webhost.sftp_enabled
            )
        if (
            "webhost_developer_ssh_enabled" in update
            and update["webhost_developer_ssh_enabled"] is not None
        ):
            self.webhost.developer_ssh_enabled = _parse_bool(
                update["webhost_developer_ssh_enabled"],
                self.webhost.developer_ssh_enabled,
            )
        if (
            "webhost_ssh_public_key" in update
            and update["webhost_ssh_public_key"] is not None
        ):
            self.webhost.ssh_public_key = str(update["webhost_ssh_public_key"]).strip()
        if "nas_enabled" in update and update["nas_enabled"] is not None:
            self.nas.enabled = _parse_bool(update["nas_enabled"], self.nas.enabled)
        if "nas_share_name" in update and update["nas_share_name"]:
            self.nas.share_name = str(update["nas_share_name"]).strip()
        if "nas_read_only" in update and update["nas_read_only"] is not None:
            self.nas.read_only = _parse_bool(
                update["nas_read_only"], self.nas.read_only
            )
        if "nas_guest_ok" in update and update["nas_guest_ok"] is not None:
            self.nas.guest_ok = _parse_bool(update["nas_guest_ok"], self.nas.guest_ok)
        if "nas_username" in update and update["nas_username"]:
            self.nas.username = str(update["nas_username"]).strip()
        if "nas_password" in update and update["nas_password"] is not None:
            self.nas.password = str(update["nas_password"])
        if "kodi_enabled" in update and update["kodi_enabled"] is not None:
            self.kodi.enabled = _parse_bool(update["kodi_enabled"], self.kodi.enabled)

    def to_toml(self) -> str:
        lines = [
            "#",
            "# Victoria Appliance Configuration",
            "# Automatically maintained by Victoria Assistant",
            "#",
            "",
            "[daemon]",
            f"host = {_toml_string(self.daemon.host)}",
            f"port = {self.daemon.port}",
            f"auth_token = {_toml_string(self.daemon.auth_token)}",
            "",
            "[audio]",
            f"capture_device = {_toml_string(self.audio.capture_device)}",
            f"playback_device = {_toml_string(self.audio.playback_device)}",
            f"sample_rate = {self.audio.sample_rate}",
            f"channels = {self.audio.channels}",
            f"energy_threshold = {self.audio.energy_threshold}",
            f"silence_frames = {self.audio.silence_frames}",
            f"device_hints = {json.dumps(self.audio.device_hints)}",
            f"pulse_interval = {self.audio.pulse_interval}",
            f"preroll_frames = {self.audio.preroll_frames}",
            f"min_speech_frames = {self.audio.min_speech_frames}",
            f"max_utterance_frames = {self.audio.max_utterance_frames}",
            f"hysteresis_ratio = {self.audio.hysteresis_ratio}",
            f"preamble_ms = {self.audio.preamble_ms}",
            f"adaptive_noise = {str(self.audio.adaptive_noise).lower()}",
            "",
            "[device]",
            f"name = {_toml_string(self.device.name)}",
            "",
            "[user]",
            f"name = {_toml_string(self.user.name)}",
            "",
            "[brain]",
            f"db_path = {_toml_string(self.brain.db_path)}",
            f"default_provider = {_toml_string(self.brain.default_provider)}",
            f"system_prompt = {_toml_string(self.brain.system_prompt)}",
            "",
            "[providers.gemini]",
            f"api_key = {_toml_string(self.providers.gemini.api_key)}",
            f"model = {_toml_string(self.providers.gemini.model)}",
            f"max_tokens = {self.providers.gemini.max_tokens}",
            "",
            "[providers.openai]",
            f"api_key = {_toml_string(self.providers.openai.api_key)}",
            f"base_url = {_toml_string(self.providers.openai.base_url)}",
            f"model = {_toml_string(self.providers.openai.model)}",
            f"max_tokens = {self.providers.openai.max_tokens}",
            "",
            "[providers.groq]",
            f"api_key = {_toml_string(self.providers.groq.api_key)}",
            f"base_url = {_toml_string(self.providers.groq.base_url)}",
            f"model = {_toml_string(self.providers.groq.model)}",
            f"max_tokens = {self.providers.groq.max_tokens}",
            "",
            "[providers.ollama]",
            *(
                [f"api_key = {_toml_string(self.providers.ollama.api_key)}"]
                if self.providers.ollama.api_key
                else []
            ),
            f"base_url = {_toml_string(self.providers.ollama.base_url)}",
            f"model = {_toml_string(self.providers.ollama.model)}",
            f"max_tokens = {self.providers.ollama.max_tokens}",
            "",
            "[google]",
            f"client_id = {_toml_string(self.google.client_id)}",
            f"client_secret = {_toml_string(self.google.client_secret)}",
            f"refresh_token = {_toml_string(self.google.refresh_token)}",
            "",
            "[gui]",
            f"dimensions = {_toml_string(self.gui.dimensions)}",
            f"orientation = {self.gui.orientation}",
            "",
            "[display]",
            f"dim_after_seconds = {self.display.dim_after_seconds}",
            f"blank_after_seconds = {self.display.blank_after_seconds}",
            f"wake_on_voice = {str(self.display.wake_on_voice).lower()}",
            f"display_dpi = {self.display.display_dpi}",
            f"display_scale = {self.display.display_scale:.2f}",
            f"font_scale = {self.display.font_scale:.2f}",
            "",
            "[wake]",
            f"enabled = {str(self.wake.enabled).lower()}",
            f"engine = {_toml_string(self.wake.engine)}",
            f"model_path = {_toml_string(self.wake.model_path)}",
            f"threshold = {self.wake.threshold}",
            f"phrase = {_toml_string(self.wake.phrase)}",
            "",
            "[weather]",
            f"latitude = {self.weather.latitude}",
            f"longitude = {self.weather.longitude}",
            f"units = {_toml_string(self.weather.units)}",
            "",
            "[speech]",
            f"stt_engine = {_toml_string(self.speech.stt_engine)}",
            f"stt_model_path = {_toml_string(self.speech.stt_model_path)}",
            f"tts_engine = {_toml_string(self.speech.tts_engine)}",
            f"tts_model_path = {_toml_string(self.speech.tts_model_path)}",
            f"language = {_toml_string(self.speech.language)}",
            f"google_cloud_api_key = {_toml_string(self.speech.google_cloud_api_key)}",
            "",
            "[smarthome]",
            f"provider = {_toml_string(self.smarthome.provider)}",
            f"ha_url = {_toml_string(self.smarthome.ha_url)}",
            f"ha_token = {_toml_string(self.smarthome.ha_token)}",
            f"tuya_device_id = {_toml_string(self.smarthome.tuya_device_id)}",
            f"tuya_ip = {_toml_string(self.smarthome.tuya_ip)}",
            f"tuya_local_key = {_toml_string(self.smarthome.tuya_local_key)}",
            f"tuya_version = {self.smarthome.tuya_version}",
            f"tuya_codes_path = {_toml_string(self.smarthome.tuya_codes_path)}",
            "",
            "[spotify]",
            f"soloist_api_key = {_toml_string(self.spotify.soloist_api_key)}",
            f"client_id = {_toml_string(self.spotify.client_id)}",
            f"client_secret = {_toml_string(self.spotify.client_secret)}",
            f"refresh_token = {_toml_string(self.spotify.refresh_token)}",
            f"device_name = {_toml_string(self.spotify.device_name)}",
            f"soloist_ws_url = {_toml_string(self.spotify.soloist_ws_url)}",
            "",
            "[i18n]",
            f"default_language = {_toml_string(self.i18n.default_language)}",
            f"custom_locales_dir = {_toml_string(self.i18n.custom_locales_dir)}",
            "",
            "[webhost]",
            f"enabled = {str(self.webhost.enabled).lower()}",
            f"port = {self.webhost.port}",
            f"root_dir = {_toml_string(self.webhost.root_dir)}",
            f"sftp_enabled = {str(self.webhost.sftp_enabled).lower()}",
            f"developer_ssh_enabled = {str(self.webhost.developer_ssh_enabled).lower()}",
            f"ssh_public_key = {_toml_string(self.webhost.ssh_public_key)}",
            "",
            "[nas]",
            f"enabled = {str(self.nas.enabled).lower()}",
            f"share_name = {_toml_string(self.nas.share_name)}",
            f"mount_path = {_toml_string(self.nas.mount_path)}",
            f"read_only = {str(self.nas.read_only).lower()}",
            f"guest_ok = {str(self.nas.guest_ok).lower()}",
            f"username = {_toml_string(self.nas.username)}",
            f"password = {_toml_string(self.nas.password)}",
            "",
            "[kodi]",
            f"enabled = {str(self.kodi.enabled).lower()}",
            "",
        ]
        return "\n".join(lines)

    def save(self, path: Optional[Path] = None) -> Path:
        target = path
        if not target:
            if self.loaded_path:
                target = Path(self.loaded_path)
            else:
                config_dir = Path.home() / ".config" / "victoria"
                config_dir.mkdir(parents=True, exist_ok=True)
                try:
                    os.chmod(config_dir, 0o700)
                except OSError:
                    pass
                target = config_dir / "victoria.toml"
        target.parent.mkdir(parents=True, exist_ok=True)
        try:
            os.chmod(target.parent, 0o700)
        except OSError:
            pass
        content = self.to_toml()
        import tempfile

        tmp_path: Optional[Path] = None
        try:
            with tempfile.NamedTemporaryFile(
                mode="w",
                dir=target.parent,
                prefix=f".{target.name}.",
                suffix=".tmp",
                delete=False,
                encoding="utf-8",
            ) as f:
                tmp_path = Path(f.name)
                f.write(content)
            try:
                os.chmod(tmp_path, 0o600)
            except OSError:
                pass
            os.replace(tmp_path, target)
        except Exception:
            if tmp_path is not None and tmp_path.exists():
                try:
                    tmp_path.unlink()
                except OSError:
                    pass
            raise
        self.loaded_path = str(target)
        return target
