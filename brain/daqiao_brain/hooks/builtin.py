#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import datetime
import platform
import re
import time
from typing import Any

from ..db import normalize_query
from ..i18n import detect_language, t
from .base import BaseHook, HookResult


class TimeHook(BaseHook):
    @property
    def name(self) -> str:
        return "time"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        folded = normalize_query(query, strip_diacritics=True)
        patterns = [
            r"\b(what('s| is) the time)\b",
            r"\b(current time)\b",
            r"\b(what time is it)\b",
            r"\b(today('s| is) date)\b",
            r"\b(what day is it)\b",
            r"\b(may gio)\b",
            r"\b(ngay may)\b",
            r"\b(thu may)\b",
            r"今何時",
            r"何時",
            r"何日",
            r"今日の日付",
        ]
        return any(re.search(p, q) for p in patterns) or any(
            re.search(p, folded) for p in patterns
        )

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        now = datetime.datetime.now()
        folded = normalize_query(query, strip_diacritics=True)
        lang = context.get("language") if context else None
        if not lang:
            detected = detect_language(query)
            if any(k in folded for k in ["may gio", "ngay may", "thu may", "hom nay"]):
                lang = "vi"
            else:
                lang = detected

        if (
            "date" in folded
            or "day" in folded
            or "ngay" in folded
            or "thu" in folded
            or "日" in query
            or "日付" in query
        ):
            if lang == "vi":
                days = [
                    "Thứ Hai",
                    "Thứ Ba",
                    "Thứ Tư",
                    "Thứ Năm",
                    "Thứ Sáu",
                    "Thứ Bảy",
                    "Chủ Nhật",
                ]
                day_str = days[now.weekday()]
                resp = f"Hôm nay là {day_str}, ngày {now.day} tháng {now.month} năm {now.year}."
            elif lang == "ja":
                days = [
                    "月曜日",
                    "火曜日",
                    "水曜日",
                    "木曜日",
                    "金曜日",
                    "土曜日",
                    "日曜日",
                ]
                day_str = days[now.weekday()]
                resp = f"今日は{now.year}年{now.month}月{now.day}日（{day_str}）です。"
            else:
                resp = now.strftime("Today is %A, %B %d, %Y.")
        else:
            if lang == "vi":
                period = (
                    "sáng" if now.hour < 12 else ("chiều" if now.hour < 18 else "tối")
                )
                h12 = now.hour % 12 or 12
                resp = f"Bây giờ là {h12}:{now.minute:02d} {period}."
            elif lang == "ja":
                resp = f"現在の時刻は{now.hour}時{now.minute:02d}分です。"
            else:
                resp = now.strftime("The current time is %I:%M %p.")
        return HookResult(handled=True, response=resp)


class SystemInfoHook(BaseHook):
    @property
    def name(self) -> str:
        return "system_info"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        folded = normalize_query(query, strip_diacritics=True)
        phrases = [
            "system status",
            "device info",
            "what platform",
            "hardware status",
            "thong tin he thong",
            "trang thai he thong",
            "trang thai thiet bi",
        ]
        return any(p in q or p in folded for p in phrases)

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        lang = context.get("language") or detect_language(query)
        info = t(
            "system.info",
            lang=lang,
            system=platform.system(),
            machine=platform.machine(),
            node=platform.node(),
        )
        return HookResult(
            handled=True,
            response=info,
            data={"system": platform.system(), "machine": platform.machine()},
        )


class OfflineKnowledgeHook(BaseHook):
    def __init__(self, db: Any = None):
        self.db = db

    @property
    def name(self) -> str:
        return "offline_knowledge"

    def can_handle(self, query: str) -> bool:
        if self.db is None:
            return False
        return self.db.get_offline_knowledge(query) is not None

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        db = self.db or context.get("db")
        if not db:
            return HookResult(handled=False)
        answer = db.get_offline_knowledge(query)
        if answer:
            return HookResult(handled=True, response=answer)
        return HookResult(handled=False)


class NoteHook(BaseHook):
    def __init__(self, db: Any = None):
        self.db = db

    @property
    def name(self) -> str:
        return "notes"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        triggers = [
            "take a note",
            "save note",
            "add note",
            "create note",
            "list notes",
            "show notes",
            "read my notes",
            "my notes",
        ]
        return any(t in q for t in triggers)

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        db = self.db or context.get("db")
        if not db:
            return HookResult(handled=False)

        q = query.lower()
        if any(
            t in q for t in ["list notes", "show notes", "read my notes", "my notes"]
        ):
            notes = db.get_active_notes(limit=5)
            if not notes:
                return HookResult(
                    handled=True, response="You don't have any saved notes."
                )
            items = "; ".join(f"{i + 1}. {n['content']}" for i, n in enumerate(notes))
            return HookResult(handled=True, response=f"Here are your notes: {items}")

        cleaned = re.sub(
            r"^(take a note|save note|add note|create note)[\s:]*",
            "",
            query,
            flags=re.IGNORECASE,
        ).strip()
        if cleaned:
            note_id = db.add_note(cleaned)
            return HookResult(
                handled=True,
                response=f"Note saved: {cleaned}",
                data={"note_id": note_id, "content": cleaned},
            )
        return HookResult(handled=True, response="What would you like me to note down?")


class AlarmHook(BaseHook):
    def __init__(self, db: Any = None):
        self.db = db

    @property
    def name(self) -> str:
        return "alarm"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        triggers = [
            "set a timer",
            "set timer",
            "set an alarm",
            "set alarm",
            "list alarms",
            "list timers",
        ]
        return any(t in q for t in triggers)

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        db = self.db or context.get("db")
        if not db:
            return HookResult(handled=False)

        q = query.lower()
        if "list" in q:
            pending = db.get_pending_alarms()
            if not pending:
                return HookResult(handled=True, response="No active timers or alarms.")
            items = ", ".join(
                f"{a['label']} (due in {max(0, int(a['trigger_at'] - time.time()))}s)"
                for a in pending
            )
            return HookResult(handled=True, response=f"Active timers: {items}")

        match = re.search(r"(\d+)\s*(second|sec|minute|min|hour|hr)s?", q)
        if match:
            val = int(match.group(1))
            unit = match.group(2)
            if "sec" in unit:
                duration_sec = val
            elif "min" in unit:
                duration_sec = val * 60
            elif "hour" in unit or "hr" in unit:
                duration_sec = val * 3600
            else:
                duration_sec = val * 60

            trigger_at = time.time() + duration_sec
            label = f"Timer for {val} {match.group(2)}"
            alarm_id = db.add_alarm(label=label, trigger_at=trigger_at)
            suffix = "s" if val != 1 else ""
            return HookResult(
                handled=True,
                response=f"Timer set for {val} {match.group(2)}{suffix}.",
                data={"alarm_id": alarm_id, "trigger_at": trigger_at},
            )

        return HookResult(
            handled=True,
            response="Please specify a duration, for example: set a timer for 5 minutes.",
        )


class UserNameHook(BaseHook):
    def __init__(self, db: Any = None):
        self.db = db

    @property
    def name(self) -> str:
        return "user_name"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        triggers = [
            "my name is",
            "call me",
            "what is my name",
            "what's my name",
            "who am i",
            "do you know my name",
        ]
        return any(t in q for t in triggers)

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        db = self.db or context.get("db")
        if not db:
            return HookResult(handled=False)

        q = query.lower()
        if any(
            t in q
            for t in [
                "what is my name",
                "what's my name",
                "who am i",
                "do you know my name",
            ]
        ):
            name = db.get_setting("user_name")
            if name:
                return HookResult(handled=True, response=f"Your name is {name}.")
            return HookResult(
                handled=True,
                response=(
                    "I don't know your name yet. You can set it by saying"
                    " 'call me [name]' or 'my name is [name]'."
                ),
            )

        match = re.search(
            r"(?:my name is|call me)\s+([A-Za-z0-9_-]+)", query, re.IGNORECASE
        )
        if match:
            new_name = match.group(1).strip()
            db.set_setting("user_name", new_name)
            return HookResult(
                handled=True,
                response=f"Nice to meet you, {new_name}. I will remember that.",
                data={"user_name": new_name},
            )

        return HookResult(handled=False)
