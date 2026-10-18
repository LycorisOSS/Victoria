#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, Optional

try:
    import tomllib
except ModuleNotFoundError:
    try:
        import tomli as tomllib  # type: ignore
    except ModuleNotFoundError:
        tomllib = None  # type: ignore


@dataclass
class DaemonConfig:
    host: str = "127.0.0.1"
    port: int = 48123


@dataclass
class AudioConfig:
    capture_device: str = "default"
    playback_device: str = "default"
    sample_rate: int = 16000
    channels: int = 1
    energy_threshold: float = 2000.0
    silence_frames: int = 15
    device_hints: list[str] = field(
        default_factory=lambda: [
            "usb-audio",
            "usb",
            "respeaker",
            "seeed",
            "jabra",
            "emeet",
            "luna",
        ]
    )


@dataclass
class UserConfig:
    name: str = ""


@dataclass
class BrainConfig:
    db_path: str = "daqiao.db"
    default_provider: str = "gemini"


@dataclass
class ProviderConfig:
    api_key: str = ""
    base_url: str = ""
    model: str = ""


@dataclass
class ProvidersConfig:
    gemini: ProviderConfig = field(
        default_factory=lambda: ProviderConfig(model="gemini-1.5-flash")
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


@dataclass
class GuiConfig:
    dimensions: str = "480,480"
    orientation: int = 0


@dataclass
class SpeechConfig:
    stt_engine: str = "faster_whisper"
    stt_model_path: str = ""
    tts_engine: str = "piper"
    tts_model_path: str = ""
    language: str = "vi"


@dataclass
class SmartHomeConfig:
    provider: str = "mock"  # "mock", "homeassistant", "mqtt"
    ha_url: str = "http://localhost:8123"
    ha_token: str = ""
    mqtt_host: str = "localhost"
    mqtt_port: int = 1883
    mqtt_topic_prefix: str = "daqiao/home"


@dataclass
class SpotifyConfig:
    client_id: str = ""
    client_secret: str = ""
    redirect_uri: str = "http://localhost:8888/callback"
    device_name: str = "Daqiao Speaker"
    mock_mode: bool = True


@dataclass
class I18nConfig:
    default_language: str = "vi"
    custom_locales_dir: str = ""


@dataclass
class AppConfig:
    daemon: DaemonConfig = field(default_factory=DaemonConfig)
    audio: AudioConfig = field(default_factory=AudioConfig)
    user: UserConfig = field(default_factory=UserConfig)
    brain: BrainConfig = field(default_factory=BrainConfig)
    providers: ProvidersConfig = field(default_factory=ProvidersConfig)
    gui: GuiConfig = field(default_factory=GuiConfig)
    speech: SpeechConfig = field(default_factory=SpeechConfig)
    smarthome: SmartHomeConfig = field(default_factory=SmartHomeConfig)
    spotify: SpotifyConfig = field(default_factory=SpotifyConfig)
    i18n: I18nConfig = field(default_factory=I18nConfig)

    @classmethod
    def find_and_load(cls, explicit_path: Optional[str] = None) -> "AppConfig":
        if explicit_path:
            p = Path(explicit_path)
            if p.is_file():
                return cls.from_file(p)

        candidates = [
            Path("daqiao.toml"),
            Path.home() / ".config" / "daqiao" / "daqiao.toml",
            Path("/etc/daqiao/daqiao.toml"),
        ]

        for candidate in candidates:
            if candidate.is_file():
                return cls.from_file(candidate)

        return cls()

    @classmethod
    def from_file(cls, path: Path) -> "AppConfig":
        if tomllib is None:
            return cls()

        with open(path, "rb") as f:
            data = tomllib.load(f)

        return cls.from_dict(data)

    @classmethod
    def from_dict(cls, data: Dict[str, Any]) -> "AppConfig":
        daemon_data = data.get("daemon", {})
        audio_data = data.get("audio", {})
        user_data = data.get("user", {})
        brain_data = data.get("brain", {})
        providers_data = data.get("providers", {})
        gui_data = data.get("gui", {})
        speech_data = data.get("speech", {})
        smarthome_data = data.get("smarthome", {})
        spotify_data = data.get("spotify", {})
        i18n_data = data.get("i18n", {})

        gemini_data = providers_data.get("gemini", {})
        openai_data = providers_data.get("openai", {})
        groq_data = providers_data.get("groq", {})

        import os

        default_lang = (
            i18n_data.get("default_language")
            or speech_data.get("language")
            or os.environ.get("DAQIAO_LANGUAGE")
            or "vi"
        )

        return cls(
            daemon=DaemonConfig(
                host=daemon_data.get("host", "127.0.0.1"),
                port=daemon_data.get("port", 48123),
            ),
            audio=AudioConfig(
                capture_device=audio_data.get("capture_device", "default"),
                playback_device=audio_data.get("playback_device", "default"),
                sample_rate=audio_data.get("sample_rate", 16000),
                channels=audio_data.get("channels", 1),
                energy_threshold=float(audio_data.get("energy_threshold", 2000.0)),
                silence_frames=audio_data.get("silence_frames", 15),
                device_hints=audio_data.get(
                    "device_hints",
                    [
                        "usb-audio",
                        "usb",
                        "respeaker",
                        "seeed",
                        "jabra",
                        "emeet",
                        "luna",
                    ],
                ),
            ),
            user=UserConfig(
                name=user_data.get("name", ""),
            ),
            brain=BrainConfig(
                db_path=brain_data.get("db_path", "daqiao.db"),
                default_provider=brain_data.get("default_provider", "gemini"),
            ),
            providers=ProvidersConfig(
                gemini=ProviderConfig(
                    api_key=gemini_data.get("api_key", ""),
                    model=gemini_data.get("model", "gemini-1.5-flash"),
                ),
                openai=ProviderConfig(
                    api_key=openai_data.get("api_key", ""),
                    base_url=openai_data.get("base_url", "https://api.openai.com/v1"),
                    model=openai_data.get("model", "gpt-4o-mini"),
                ),
                groq=ProviderConfig(
                    api_key=groq_data.get("api_key", ""),
                    base_url=groq_data.get(
                        "base_url", "https://api.groq.com/openai/v1"
                    ),
                    model=groq_data.get("model", "llama-3.3-70b-versatile"),
                ),
            ),
            gui=GuiConfig(
                dimensions=gui_data.get("dimensions", "480,480"),
                orientation=gui_data.get("orientation", 0),
            ),
            speech=SpeechConfig(
                stt_engine=speech_data.get("stt_engine", "faster_whisper"),
                stt_model_path=speech_data.get("stt_model_path", ""),
                tts_engine=speech_data.get("tts_engine", "piper"),
                tts_model_path=speech_data.get("tts_model_path", ""),
                language=default_lang,
            ),
            smarthome=SmartHomeConfig(
                provider=smarthome_data.get("provider", "mock"),
                ha_url=smarthome_data.get("ha_url", "http://localhost:8123"),
                ha_token=smarthome_data.get("ha_token", ""),
                mqtt_host=smarthome_data.get("mqtt_host", "localhost"),
                mqtt_port=int(smarthome_data.get("mqtt_port", 1883)),
                mqtt_topic_prefix=smarthome_data.get(
                    "mqtt_topic_prefix", "daqiao/home"
                ),
            ),
            spotify=SpotifyConfig(
                client_id=spotify_data.get("client_id", ""),
                client_secret=spotify_data.get("client_secret", ""),
                redirect_uri=spotify_data.get(
                    "redirect_uri", "http://localhost:8888/callback"
                ),
                device_name=spotify_data.get("device_name", "Daqiao Speaker"),
                mock_mode=spotify_data.get("mock_mode", True),
            ),
            i18n=I18nConfig(
                default_language=default_lang,
                custom_locales_dir=i18n_data.get("custom_locales_dir", ""),
            ),
        )
