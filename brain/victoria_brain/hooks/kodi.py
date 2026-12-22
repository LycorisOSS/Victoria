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
    """Start or stop victoria-kodi.service, restoring victoria-gui on exit."""
    act = (action or "").strip().lower()
    if act not in ("launch", "exit"):
        return False, f"Unknown Kodi action: {action}"

    if not os.path.exists("/etc/systemd/system/victoria-kodi.service"):
        return False, "Kodi service is not installed on this device."

    if act == "launch" and not (
        shutil.which("kodi-standalone") or shutil.which("kodi")
    ):
        return False, "Kodi is not installed."

    systemctl_action = "start" if act == "launch" else "stop"
    for cmd in (
        ["systemctl", systemctl_action, "victoria-kodi.service"],
        ["sudo", "-n", "systemctl", systemctl_action, "victoria-kodi.service"],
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
                msg = "Launching Kodi." if act == "launch" else "Returning to Victoria."
                return True, msg
            logger.warning(
                "Kodi command %s failed (exit %s): %s",
                " ".join(cmd),
                res.returncode,
                (res.stderr or res.stdout).strip(),
            )
        except Exception as exc:
            logger.debug("Kodi systemctl %s failed: %s", systemctl_action, exc)

    return False, f"Could not {act} Kodi."


class KodiHook(BaseHook):
    """Handles voice commands to launch or exit Kodi."""

    def __init__(
        self,
        spotify_client: Any = None,
        is_enabled: Any = None,
    ) -> None:
        self.spotify_client = spotify_client
        self._is_enabled = is_enabled

    @property
    def name(self) -> str:
        return "kodi"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        if any(t in q for t in _EXIT_TRIGGERS):
            return True
        if self._is_enabled is not None and not self._is_enabled():
            return False
        return any(t in q for t in _LAUNCH_TRIGGERS)

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        q = query.lower()
        action = "exit" if any(t in q for t in _EXIT_TRIGGERS) else "launch"
        ok, msg = control_kodi(action)
        if ok and action == "launch" and self.spotify_client is not None:
            try:
                self.spotify_client.pause()
            except Exception:
                pass
        data = (
            {"action": action, "suppress_spotify_resume": True}
            if ok and action == "launch"
            else None
        )
        return HookResult(handled=True, response=msg, data=data)
