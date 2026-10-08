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


@dataclass
class BrainConfig:
    db_path: str = "daqiao.db"
    default_provider: str = "gemini"


@dataclass
class GuiConfig:
    dimensions: str = "480,480"
    orientation: int = 0


@dataclass
class AppConfig:
    daemon: DaemonConfig = field(default_factory=DaemonConfig)
    audio: AudioConfig = field(default_factory=AudioConfig)
    brain: BrainConfig = field(default_factory=BrainConfig)
    gui: GuiConfig = field(default_factory=GuiConfig)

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
        brain_data = data.get("brain", {})
        gui_data = data.get("gui", {})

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
            ),
            brain=BrainConfig(
                db_path=brain_data.get("db_path", "daqiao.db"),
                default_provider=brain_data.get("default_provider", "gemini"),
            ),
            gui=GuiConfig(
                dimensions=gui_data.get("dimensions", "480,480"),
                orientation=gui_data.get("orientation", 0),
            ),
        )
