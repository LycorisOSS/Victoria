#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from .base import BaseHook, HookRegistry, HookResult
from .builtin import (
    AlarmHook,
    NoteHook,
    OfflineKnowledgeHook,
    SystemInfoHook,
    TimeHook,
    UserNameHook,
)
from .smarthome import SmartHomeHook, detect_language

__all__ = [
    "AlarmHook",
    "BaseHook",
    "HookRegistry",
    "HookResult",
    "NoteHook",
    "OfflineKnowledgeHook",
    "SmartHomeHook",
    "SystemInfoHook",
    "TimeHook",
    "UserNameHook",
    "detect_language",
]
