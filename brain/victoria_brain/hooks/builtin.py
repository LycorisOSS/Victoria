#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import calendar
import datetime
import platform
import re
import time
from typing import Any, Optional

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
        r"\b(what('s| is| was| will be) (the )?(day|date))\b",
        r"\b(what day (is|was|will) (it|today|tomorrow|yesterday|the day after tomorrow|the day before yesterday))\b",
        r"\b(what('s| is) (tomorrow|yesterday)('s)? (date|day))\b",
        r"\b(what (date|day) is (in \d+ days|\d+ days (from now|ago)|next \w+|last \w+))\b",
        r"\b(when is next (monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b",
        r"\b(how many days (until|till|left until|to|in))\b",
        r"\b(is \d{4} a leap year)\b",
        r"\b(may gio)\b",
        r"\b(ngay may)\b",
        r"\b(thu may)\b",
        r"\b(ngay mai|hom qua|ngay kia|ngay mot|hom kia)\b.*\b(la |thu |ngay )\b",
        r"\b(con bao nhieu ngay (nua )?(den|toi))\b",
        r"\b(thang \d{1,2} co bao nhieu ngay)\b",
        r"\b(nam \d{4} co phai nam nhuan)\b",
        r"今何時",
        r"何時",
        r"何日",
        r"何曜日",
        r"今日の日付",
        r"あと何日",
    ]
]

_WEATHER_EXCLUDE_RE = re.compile(
    r"\b(weather|rain|snow|forecast|temperature|temp|sunny|cloudy|wind|humid|"
    r"thoi tiet|mua|nang|nhiet do|do am|gio)\b|天気|雨|雪|気温|予報",
    re.IGNORECASE,
)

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

_EN_WEEKDAYS = {
    "monday": 0,
    "tuesday": 1,
    "wednesday": 2,
    "thursday": 3,
    "friday": 4,
    "saturday": 5,
    "sunday": 6,
}
_VI_WEEKDAYS_MAP = {
    "thu hai": 0,
    "thu 2": 0,
    "thu ba": 1,
    "thu 3": 1,
    "thu tu": 2,
    "thu 4": 2,
    "thu nam": 3,
    "thu 5": 3,
    "thu sau": 4,
    "thu 6": 4,
    "thu bay": 5,
    "thu 7": 5,
    "chu nhat": 6,
}
_EN_MONTHS = {
    "january": 1,
    "jan": 1,
    "february": 2,
    "feb": 2,
    "march": 3,
    "mar": 3,
    "april": 4,
    "apr": 4,
    "may": 5,
    "june": 6,
    "jun": 6,
    "july": 7,
    "jul": 7,
    "august": 8,
    "aug": 8,
    "september": 9,
    "sep": 9,
    "sept": 9,
    "october": 10,
    "oct": 10,
    "november": 11,
    "nov": 11,
    "december": 12,
    "dec": 12,
}


def _format_date_sentence(target: datetime.date, label: str, lang: str) -> str:
    if lang == "vi":
        day_name = VI_WEEKDAYS[target.weekday()]
        return (
            f"{label} là {day_name}, ngày {target.day} "
            f"tháng {target.month} năm {target.year}."
        )
    if lang == "ja":
        day_name = JA_WEEKDAYS[target.weekday()]
        return f"{label}は{target.year}年{target.month}月{target.day}日（{day_name}）です。"
    return (
        f"{label} {target.strftime('%A')}, "
        f"{target.strftime('%B')} {target.day}, {target.year}."
    )


def _next_occurrence(month: int, day: int, today: datetime.date) -> datetime.date:
    for offset in range(5):
        year = today.year + offset
        try:
            candidate = datetime.date(year, month, day)
        except ValueError:
            continue
        if candidate >= today:
            return candidate
    raise ValueError(f"Invalid calendar date: {month}/{day}")


def _resolve_relative_day(
    query: str, folded: str, today: datetime.date, lang: str
) -> Optional[str]:
    # Day after tomorrow / day before yesterday first (more specific than tomorrow/yesterday).
    if (
        "day after tomorrow" in folded
        or "ngay kia" in folded
        or "ngay mot" in folded
        or "明後日" in query
    ):
        target = today + datetime.timedelta(days=2)
        label = {"vi": "Ngày kia", "ja": "明後日"}.get(
            lang, "The day after tomorrow is"
        )
        return _format_date_sentence(target, label, lang)

    if "day before yesterday" in folded or "hom kia" in folded or "一昨日" in query:
        target = today - datetime.timedelta(days=2)
        label = {"vi": "Hôm kia", "ja": "一昨日"}.get(
            lang, "The day before yesterday was"
        )
        return _format_date_sentence(target, label, lang)

    if "tomorrow" in folded or "ngay mai" in folded or "明日" in query:
        target = today + datetime.timedelta(days=1)
        label = {"vi": "Ngày mai", "ja": "明日"}.get(lang, "Tomorrow is")
        return _format_date_sentence(target, label, lang)

    if "yesterday" in folded or "hom qua" in folded or "昨日" in query:
        target = today - datetime.timedelta(days=1)
        label = {"vi": "Hôm qua", "ja": "昨日"}.get(lang, "Yesterday was")
        return _format_date_sentence(target, label, lang)

    # Numeric offset: "in N days", "N days ago", "N ngày nữa", "N ngày trước".
    m_future = re.search(
        r"\b(?:in\s+(\d+)\s+days?|(\d+)\s+days?\s+from\s+now|(\d+)\s+ngay\s+nua)\b",
        folded,
    ) or re.search(r"(\d+)日後", query)
    if m_future:
        n = int(next(g for g in m_future.groups() if g is not None))
        if n <= 3650:
            target = today + datetime.timedelta(days=n)
            unit = "day" if n == 1 else "days"
            label = {
                "vi": f"{n} ngày nữa",
                "ja": f"{n}日後",
            }.get(lang, f"In {n} {unit} it will be")
            return _format_date_sentence(target, label, lang)

    m_past = re.search(
        r"\b(?:(\d+)\s+days?\s+ago|(\d+)\s+ngay\s+truoc)\b", folded
    ) or re.search(r"(\d+)日前", query)
    if m_past:
        n = int(next(g for g in m_past.groups() if g is not None))
        if n <= 3650:
            target = today - datetime.timedelta(days=n)
            unit = "day" if n == 1 else "days"
            label = {
                "vi": f"{n} ngày trước",
                "ja": f"{n}日前",
            }.get(lang, f"{n} {unit} ago was")
            return _format_date_sentence(target, label, lang)

    # Next / last weekday.
    for name, wd in _EN_WEEKDAYS.items():
        if f"next {name}" in folded:
            delta = (wd - today.weekday()) % 7 or 7
            target = today + datetime.timedelta(days=delta)
            return _format_date_sentence(target, f"Next {name.capitalize()} is", lang)
        if f"last {name}" in folded:
            delta = (today.weekday() - wd) % 7 or 7
            target = today - datetime.timedelta(days=delta)
            return _format_date_sentence(target, f"Last {name.capitalize()} was", lang)

    for vi_name, wd in _VI_WEEKDAYS_MAP.items():
        if vi_name in folded and ("tuan sau" in folded or "tuan toi" in folded):
            delta = (wd - today.weekday()) % 7 or 7
            target = today + datetime.timedelta(days=delta)
            return _format_date_sentence(target, f"{VI_WEEKDAYS[wd]} tuần sau", "vi")
        if vi_name in folded and "tuan truoc" in folded:
            delta = (today.weekday() - wd) % 7 or 7
            target = today - datetime.timedelta(days=delta)
            return _format_date_sentence(target, f"{VI_WEEKDAYS[wd]} tuần trước", "vi")

    return None


def _resolve_calendar_query(
    query: str, folded: str, today: datetime.date, lang: str
) -> Optional[str]:
    # Leap year check.
    m_leap = re.search(
        r"\b(?:is\s+(\d{4})\s+a\s+leap\s+year|nam\s+(\d{4})\s+co\s+phai\s+nam\s+nhuan)\b",
        folded,
    )
    if m_leap:
        year = int(m_leap.group(1) or m_leap.group(2))
        is_leap = calendar.isleap(year)
        if lang == "vi":
            return (
                f"Năm {year} là năm nhuận."
                if is_leap
                else f"Năm {year} không phải là năm nhuận."
            )
        if lang == "ja":
            return (
                f"{year}年はうるう年です。"
                if is_leap
                else f"{year}年はうるう年ではありません。"
            )
        return (
            f"Yes, {year} is a leap year."
            if is_leap
            else f"No, {year} is not a leap year."
        )

    # Days in a month.
    m_month_vi = re.search(
        r"\bthang\s+(\d{1,2})(?:\s+nam\s+(\d{4}))?\s+co\s+bao\s+nhieu\s+ngay\b",
        folded,
    )
    if m_month_vi:
        month = int(m_month_vi.group(1))
        year = int(m_month_vi.group(2)) if m_month_vi.group(2) else today.year
        if 1 <= month <= 12:
            days = calendar.monthrange(year, month)[1]
            return f"Tháng {month} năm {year} có {days} ngày."

    m_month_en = re.search(
        r"\bhow many days (?:are )?in\s+([a-z]+)(?:\s+(\d{4}))?\b", folded
    )
    if m_month_en and m_month_en.group(1) in _EN_MONTHS:
        month = _EN_MONTHS[m_month_en.group(1)]
        year = int(m_month_en.group(2)) if m_month_en.group(2) else today.year
        days = calendar.monthrange(year, month)[1]
        month_name = datetime.date(year, month, 1).strftime("%B")
        return f"{month_name} {year} has {days} days."

    # Countdown to holidays or explicit dates.
    if (
        re.search(r"\bhow many days (?:until|till|left until|to)\b", folded)
        or re.search(r"\bcon bao nhieu ngay (?:nua )?(?:den|toi)\b", folded)
        or "あと何日" in query
    ):
        target: Optional[datetime.date] = None
        event_label = ""
        if (
            "christmas" in folded
            or "giang sinh" in folded
            or "noel" in folded
            or "クリスマス" in query
        ):
            target = _next_occurrence(12, 25, today)
            event_label = {"vi": "Giáng Sinh", "ja": "クリスマス"}.get(
                lang, "Christmas"
            )
        elif (
            "new year" in folded
            or "nam moi" in folded
            or "お正月" in query
            or "新年" in query
        ):
            target = datetime.date(today.year + 1, 1, 1)
            event_label = {"vi": "Năm Mới", "ja": "新年"}.get(lang, "New Year's Day")
        elif "halloween" in folded:
            target = _next_occurrence(10, 31, today)
            event_label = "Halloween"
        elif "valentine" in folded:
            target = _next_occurrence(2, 14, today)
            event_label = "Valentine's Day"
        else:
            m_en_date = re.search(
                r"\b(" + "|".join(_EN_MONTHS.keys()) + r")\s+(\d{1,2})\b", folded
            )
            m_vi_date = re.search(r"\bngay\s+(\d{1,2})\s+thang\s+(\d{1,2})\b", folded)
            if m_en_date:
                month = _EN_MONTHS[m_en_date.group(1)]
                day = int(m_en_date.group(2))
                try:
                    target = _next_occurrence(month, day, today)
                    event_label = f"{target.strftime('%B')} {target.day}"
                except ValueError:
                    target = None
            elif m_vi_date:
                day = int(m_vi_date.group(1))
                month = int(m_vi_date.group(2))
                try:
                    target = _next_occurrence(month, day, today)
                    event_label = f"ngày {day} tháng {month}"
                except ValueError:
                    target = None

        if target is not None:
            diff = (target - today).days
            if lang == "vi":
                if diff == 0:
                    return f"Hôm nay chính là {event_label}."
                return f"Còn {diff} ngày nữa là đến {event_label}."
            if lang == "ja":
                if diff == 0:
                    return f"今日が{event_label}です。"
                return f"{event_label}まであと{diff}日です。"
            if diff == 0:
                return f"{event_label} is today."
            day_word = "day" if diff == 1 else "days"
            return f"There are {diff} {day_word} until {event_label}."

    return None


class TimeHook(BaseHook):
    @property
    def name(self) -> str:
        return "time"

    def can_handle(self, query: str) -> bool:
        if _WEATHER_EXCLUDE_RE.search(query):
            return False
        folded = normalize_query(query, strip_diacritics=True)
        if _WEATHER_EXCLUDE_RE.search(folded):
            return False
        return any(p.search(query) or p.search(folded) for p in TIME_PATTERNS)

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        now = datetime.datetime.now()
        today = now.date()
        folded = normalize_query(query, strip_diacritics=True)
        lang = context.get("language") if context else None
        if not lang:
            detected = detect_language(query)
            if any(
                k in folded
                for k in (
                    "may gio",
                    "ngay may",
                    "thu may",
                    "hom nay",
                    "ngay mai",
                    "hom qua",
                    "ngay kia",
                    "bao nhieu ngay",
                    "nam nhuan",
                )
            ):
                lang = "vi"
            else:
                lang = detected
        else:
            lang = str(lang).split("-")[0].lower()

        cal_resp = _resolve_calendar_query(query, folded, today, lang)
        if cal_resp:
            return HookResult(handled=True, response=cal_resp)

        rel_resp = _resolve_relative_day(query, folded, today, lang)
        if rel_resp:
            return HookResult(handled=True, response=rel_resp)

        if (
            "date" in folded
            or "day" in folded
            or "ngay" in folded
            or "thu" in folded
            or "日" in query
            or "日付" in query
            or "曜日" in query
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
