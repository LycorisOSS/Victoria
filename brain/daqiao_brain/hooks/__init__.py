#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from .base import BaseHook, HookRegistry, HookResult
from .builtin import (
    AlarmHook,
    NavigationHook,
    NoteHook,
    OfflineKnowledgeHook,
    SystemInfoHook,
    TimeHook,
    UserNameHook,
)
from .documents import DocumentHook
from .kodi import KodiHook, control_kodi
from .smarthome import SmartHomeHook, detect_language
from .usb_media import UsbMediaHook, UsbMediaPlayer

__all__ = [
    "AlarmHook",
    "BaseHook",
    "DocumentHook",
    "HookRegistry",
    "HookResult",
    "KodiHook",
    "NavigationHook",
    "NoteHook",
    "OfflineKnowledgeHook",
    "SmartHomeHook",
    "SystemInfoHook",
    "TimeHook",
    "UsbMediaHook",
    "UsbMediaPlayer",
    "UserNameHook",
    "control_kodi",
    "detect_language",
]
