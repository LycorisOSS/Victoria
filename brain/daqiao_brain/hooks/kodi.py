#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Launch or exit Kodi media center mode over systemd."""

import logging
import os
import shutil
import subprocess
from typing import Any, Tuple

from .base import BaseHook, HookResult

logger = logging.getLogger(__name__)

_LAUNCH_TRIGGERS = ("launch kodi", "open kodi", "start kodi", "mở kodi", "bật kodi")
_EXIT_TRIGGERS = (
    "exit kodi",
    "close kodi",
    "stop kodi",
    "quit kodi",
    "thoát kodi",
    "tắt kodi",
)


def control_kodi(action: str) -> Tuple[bool, str]:
    """Start or stop daqiao-kodi.service, restoring daqiao-gui on exit."""
    act = (action or "").strip().lower()
    if act not in ("launch", "exit"):
        return False, f"Unknown Kodi action: {action}"

    if not os.path.exists("/etc/systemd/system/daqiao-kodi.service"):
        return False, "Kodi service is not installed on this device."

    if act == "launch" and not (
        shutil.which("kodi-standalone") or shutil.which("kodi")
    ):
        return False, "Kodi is not installed."

    systemctl_action = "start" if act == "launch" else "stop"
    for cmd in (
        ["systemctl", systemctl_action, "daqiao-kodi.service"],
        ["sudo", "-n", "systemctl", systemctl_action, "daqiao-kodi.service"],
    ):
        try:
            res = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=15,
                check=False,
            )
            if res.returncode == 0:
                msg = "Launching Kodi." if act == "launch" else "Returning to Daqiao."
                return True, msg
        except Exception as exc:
            logger.debug("Kodi systemctl %s failed: %s", systemctl_action, exc)

    return False, f"Could not {act} Kodi."


class KodiHook(BaseHook):
    """Handles voice commands to launch or exit Kodi."""

    def __init__(self, spotify_client: Any = None) -> None:
        self.spotify_client = spotify_client

    @property
    def name(self) -> str:
        return "kodi"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        return any(t in q for t in _LAUNCH_TRIGGERS + _EXIT_TRIGGERS)

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        q = query.lower()
        action = "exit" if any(t in q for t in _EXIT_TRIGGERS) else "launch"
        if action == "launch" and self.spotify_client is not None:
            try:
                self.spotify_client.pause()
            except Exception:
                pass
        _, msg = control_kodi(action)
        data = (
            {"action": action, "suppress_spotify_resume": True}
            if action == "launch"
            else None
        )
        return HookResult(handled=True, response=msg, data=data)
