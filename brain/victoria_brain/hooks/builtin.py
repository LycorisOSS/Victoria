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
from ..timers import (
    format_duration,
    is_clock_alarm_query,
    parse_clock_time,
    parse_duration,
)
from .base import BaseHook, HookResult

TIME_PATTERNS = [
    re.compile(p, re.IGNORECASE)
    for p in [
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
]

VI_WEEKDAYS = [
    "Thứ Hai",
    "Thứ Ba",
    "Thứ Tư",
    "Thứ Năm",
    "Thứ Sáu",
    "Thứ Bảy",
    "Chủ Nhật",
]
JA_WEEKDAYS = ["月曜日", "火曜日", "水曜日", "木曜日", "金曜日", "土曜日", "日曜日"]


class TimeHook(BaseHook):
    @property
    def name(self) -> str:
        return "time"

    def can_handle(self, query: str) -> bool:
        folded = normalize_query(query, strip_diacritics=True)
        return any(p.search(query) or p.search(folded) for p in TIME_PATTERNS)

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
                resp = t(
                    "time.current_date",
                    lang="vi",
                    day_name=VI_WEEKDAYS[now.weekday()],
                    day=now.day,
                    month=now.month,
                    year=now.year,
                )
            elif lang == "ja":
                resp = t(
                    "time.current_date",
                    lang="ja",
                    day_name=JA_WEEKDAYS[now.weekday()],
                    day=now.day,
                    month=now.month,
                    year=now.year,
                )
            else:
                resp = t(
                    "time.current_date",
                    lang="en",
                    day_name=now.strftime("%A"),
                    month_name=now.strftime("%B"),
                    day=now.day,
                    year=now.year,
                )
        else:
            if lang == "vi":
                period = (
                    "sáng" if now.hour < 12 else ("chiều" if now.hour < 18 else "tối")
                )
                h12 = now.hour % 12 or 12
                time_str = f"{h12}:{now.minute:02d} {period}"
            elif lang == "ja":
                time_str = f"{now.hour}時{now.minute:02d}分"
            else:
                time_str = now.strftime("%I:%M %p")
            resp = t("time.current_time", lang=lang, time=time_str)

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

    @staticmethod
    def _language(query: str, context: dict[str, Any]) -> str:
        folded = normalize_query(query, strip_diacritics=True)
        if any(
            keyword in folded
            for keyword in [
                "hen gio",
                "huy hen gio",
                "tat hen gio",
                "con bao lau",
                "danh sach hen gio",
            ]
        ):
            return "vi"
        if "タイマー" in query or "アラーム" in query or "残り" in query:
            return "ja"
        return (context.get("language") if context else None) or detect_language(query)

    def can_handle(self, query: str) -> bool:
        folded = normalize_query(query, strip_diacritics=True)
        if "timer" in folded or "alarm" in folded:
            return True
        if any(
            keyword in folded
            for keyword in [
                "hen gio",
                "bao thuc",
                "con bao lau",
                "danh sach hen gio",
                "time remaining",
                "how much time is left",
                "how long is left",
            ]
        ):
            return True
        if any(
            keyword in folded
            for keyword in ("remind me", "reminder", "nhac toi", "nhac nho")
        ):
            if (
                parse_duration(query) is not None
                or parse_clock_time(query) is not None
                or any(
                    word in folded
                    for word in (
                        "cancel",
                        "stop",
                        "delete",
                        "list",
                        "huy",
                        "tat",
                        "danh sach",
                    )
                )
            ):
                return True
        return "タイマー" in query or "アラーム" in query or "残り" in query

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        db = self.db or context.get("db")
        if not db:
            return HookResult(handled=False)

        lang = self._language(query, context)
        folded = normalize_query(query, strip_diacritics=True)
        now = time.time()
        pending = db.get_pending_alarms()

        cancel_words = ("cancel", "stop", "delete", "huy", "tat")
        if (
            parse_duration(query) is None
            and parse_clock_time(query, now=now) is None
            and (
                any(
                    re.search(rf"\b{re.escape(word)}\b", folded)
                    for word in cancel_words
                )
                or "キャンセル" in query
            )
        ):
            if not pending:
                return HookResult(
                    handled=True,
                    response=t("timers.cancel_none", lang=lang),
                )
            cancel_all = "all" in folded or "tat ca" in folded or "すべて" in query
            targets = pending if cancel_all else pending[:1]
            for alarm in targets:
                db.update_alarm_status(alarm["id"], "cancelled")
            return HookResult(
                handled=True,
                response=t("timers.cancelled", lang=lang, count=len(targets)),
                data={
                    "alarm_id": targets[0]["id"],
                    "cancelled_ids": [a["id"] for a in targets],
                },
            )

        if "list" in folded or "danh sach" in folded or "一覧" in query:
            if not pending:
                return HookResult(
                    handled=True,
                    response=t("timers.none", lang=lang),
                )
            items = []
            for alarm in pending:
                remaining = format_duration(
                    max(0, int(alarm["trigger_at"] - now)), lang
                )
                items.append(
                    t(
                        "timers.list_item",
                        lang=lang,
                        label=alarm["label"],
                        remaining=remaining,
                    )
                )
            return HookResult(
                handled=True,
                response=t("timers.list", lang=lang, items="; ".join(items)),
            )

        if (
            any(
                keyword in folded
                for keyword in [
                    "remaining",
                    "left",
                    "con bao lau",
                    "how much time",
                    "how long",
                ]
            )
            or "残り" in query
        ):
            if not pending:
                return HookResult(
                    handled=True,
                    response=t("timers.none", lang=lang),
                )
            nearest = pending[0]
            remaining = format_duration(max(0, int(nearest["trigger_at"] - now)), lang)
            if len(pending) == 1:
                response = t("timers.remaining_one", lang=lang, duration=remaining)
            else:
                response = t(
                    "timers.remaining_many",
                    lang=lang,
                    count=len(pending),
                    duration=remaining,
                )
            return HookResult(handled=True, response=response)

        clock_seconds = parse_clock_time(query, now=now)
        dur_seconds = parse_duration(query)
        if clock_seconds is not None and (
            dur_seconds is None or is_clock_alarm_query(query)
        ):
            seconds = clock_seconds
        else:
            seconds = dur_seconds
        if seconds is None:
            return HookResult(
                handled=True,
                response=t("timers.ask_duration", lang=lang),
            )

        duration_text = format_duration(seconds, lang)
        label = duration_text
        rem_match = re.search(
            r"(?:remind\s+me\s+(?:to\s+)?|nhắc\s+tôi\s+)(.+?)(?:\s+(?:in|sau|trong)\s+.+)?$",
            query.strip(),
            flags=re.IGNORECASE,
        )
        if rem_match:
            candidate = rem_match.group(1).strip(" .?!,")
            if candidate:
                label = candidate
        trigger_at = now + seconds
        alarm_id = db.add_alarm(label=label, trigger_at=trigger_at)
        return HookResult(
            handled=True,
            response=t("timers.set", lang=lang, duration=duration_text),
            data={
                "alarm_id": alarm_id,
                "trigger_at": trigger_at,
                "duration_s": seconds,
            },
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


class NavigationHook(BaseHook):
    """Handles voice commands to open Victoria GUI screens."""

    _TARGETS: tuple[tuple[str, tuple[str, ...], str, str], ...] = (
        (
            "settings",
            (
                "open settings",
                "show settings",
                "go to settings",
                "mo cai dat",
                "bat cai dat",
                "vao cai dat",
            ),
            "Opening settings.",
            "Đang mở cài đặt.",
        ),
        (
            "smarthome",
            (
                "open smart home",
                "show smart home",
                "open home controls",
                "mo nha thong minh",
                "vao nha thong minh",
            ),
            "Opening smart home.",
            "Đang mở nhà thông minh.",
        ),
        (
            "timers",
            (
                "open timers",
                "show timers",
                "mo hen gio",
                "mo bao thuc",
            ),
            "Opening timers.",
            "Đang mở hẹn giờ.",
        ),
        (
            "home",
            (
                "go home",
                "go to home screen",
                "back to home",
                "ve man hinh chinh",
                "mo man hinh chinh",
            ),
            "Returning home.",
            "Đang về màn hình chính.",
        ),
    )

    @property
    def name(self) -> str:
        return "navigation"

    def _match(self, query: str):
        folded = normalize_query(query, strip_diacritics=True)
        for target, phrases, en_reply, vi_reply in self._TARGETS:
            for phrase in phrases:
                if re.search(rf"\b{re.escape(phrase)}\b", folded):
                    return target, en_reply, vi_reply
        return None

    def can_handle(self, query: str) -> bool:
        return self._match(query) is not None

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        matched = self._match(query)
        if matched is None:
            return HookResult(handled=False)
        target, en_reply, vi_reply = matched
        lang = (context.get("language") if context else None) or detect_language(query)
        reply = vi_reply if str(lang).lower().startswith("vi") else en_reply
        return HookResult(
            handled=True,
            response=reply,
            data={"navigate": target},
        )
