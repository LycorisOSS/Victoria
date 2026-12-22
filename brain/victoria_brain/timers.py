#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import logging
import re
import threading
import time
from datetime import datetime, timedelta
from typing import Any, Callable, Optional

from .db import AssistantDB, strip_accents

logger = logging.getLogger(__name__)

_UNIT_SECONDS = {
    "h": 3600,
    "hr": 3600,
    "hrs": 3600,
    "hour": 3600,
    "hours": 3600,
    "m": 60,
    "min": 60,
    "mins": 60,
    "minute": 60,
    "minutes": 60,
    "s": 1,
    "sec": 1,
    "secs": 1,
    "second": 1,
    "seconds": 1,
    "gio": 3600,
    "tieng": 3600,
    "phut": 60,
    "giay": 1,
    "時間": 3600,
    "分": 60,
    "秒": 1,
}

_DURATION_RE = re.compile(
    r"(\d+(?:[.,]\d+)?)\s*"
    r"(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s|gio|tieng|phut|giay|時間|分|秒)"
    r"(?![a-z])",
    re.IGNORECASE,
)

_REPLACEMENTS = (
    ("half an hour", "30 minutes"),
    ("half hour", "30 minutes"),
    ("nua gio", "30 phut"),
    ("nua tieng", "30 phut"),
    ("an hour", "1 hour"),
    ("one hour", "1 hour"),
    ("a minute", "1 minute"),
    ("one minute", "1 minute"),
    ("a second", "1 second"),
    ("one second", "1 second"),
    ("mot gio", "1 gio"),
    ("mot tieng", "1 tieng"),
    ("mot phut", "1 phut"),
    ("mot giay", "1 giay"),
)


_WORD_NUMBERS = {
    "one": "1",
    "two": "2",
    "three": "3",
    "four": "4",
    "five": "5",
    "six": "6",
    "seven": "7",
    "eight": "8",
    "nine": "9",
    "ten": "10",
    "eleven": "11",
    "twelve": "12",
    "fifteen": "15",
    "twenty": "20",
    "thirty": "30",
    "forty": "40",
    "forty-five": "45",
    "fifty": "50",
    "sixty": "60",
    "hai": "2",
    "ba": "3",
    "bon": "4",
    "nam": "5",
    "sau": "6",
    "bay": "7",
    "tam": "8",
    "chin": "9",
    "muoi": "10",
}

_WORD_NUM_RE = re.compile(
    r"\b("
    + "|".join(re.escape(w) for w in sorted(_WORD_NUMBERS, key=len, reverse=True))
    + r")\b(?=\s*(?:hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s|gio|tieng|phut|giay)\b)",
    re.IGNORECASE,
)


def _fold(query: str) -> str:
    return " ".join(strip_accents(query.lower()).split())


_CLOCK_TIME_RE = re.compile(
    r"\b(?:at|for|luc|vao luc)?\s*"
    r"(\d{1,2})(?:(?::|h|\s*gio\s*)(\d{1,2})|(?:\s*gio\s*(ruoi))|\s*gio)?\s*"
    r"(am|pm|a\.m\.|p\.m\.|sang|chieu|toi|dem)?\b",
    re.IGNORECASE,
)

_CLOCK_HINT_RE = re.compile(
    r"\b(alarm|bao thuc|luc|at|am|pm|sang|chieu|toi|dem|ruoi)\b|:\d{2}\b|\b\d{1,2}h\d{1,2}\b",
    re.IGNORECASE,
)


def is_clock_alarm_query(query: str) -> bool:
    return bool(_CLOCK_HINT_RE.search(_fold(query)))


def parse_clock_time(query: str, now: Optional[float] = None) -> Optional[int]:
    """Parse a wall-clock alarm time (e.g. '7:30 am', '19:00', '7 gio 30 sang') into seconds from now."""
    folded = _fold(query)
    for m in _CLOCK_TIME_RE.finditer(folded):
        hour_raw, min_raw, ruoi_raw, period = m.groups()
        # Require an explicit clock marker (:, h, gio, or am/pm/sang/chieu/toi/dem)
        # so bare numbers like "set alarm 5" don't misparse as 5:00.
        matched = m.group(0)
        has_marker = (
            ":" in matched
            or "gio" in matched
            or bool(period)
            or bool(re.search(r"\d+h\d+", matched))
        )
        if not has_marker:
            continue
        hour = int(hour_raw)
        minute = 30 if ruoi_raw else (int(min_raw) if min_raw else 0)
        if minute > 59 or hour > 23:
            continue
        p = (period or "").replace(".", "").lower()
        if p in ("pm", "chieu", "toi"):
            if 1 <= hour <= 11:
                hour += 12
        elif p in ("am", "sang", "dem"):
            if hour == 12:
                hour = 0
        current = datetime.fromtimestamp(now if now is not None else time.time())
        target = current.replace(hour=hour, minute=minute, second=0, microsecond=0)
        if target <= current:
            target += timedelta(days=1)
        return max(1, int((target - current).total_seconds()))
    return None


def parse_duration(query: str) -> Optional[int]:
    folded = _fold(query)
    for source, target in _REPLACEMENTS:
        folded = folded.replace(source, target)
    folded = _WORD_NUM_RE.sub(lambda m: _WORD_NUMBERS[m.group(1).lower()], folded)

    total_seconds = 0.0
    for value, unit in _DURATION_RE.findall(folded):
        multiplier = _UNIT_SECONDS.get(unit.lower())
        if multiplier is None:
            continue
        total_seconds += float(value.replace(",", ".")) * multiplier

    if total_seconds <= 0:
        return None
    return int(round(total_seconds))


def format_duration(seconds: int, lang: str = "en") -> str:
    seconds = max(0, int(seconds))
    hours, remainder = divmod(seconds, 3600)
    minutes, secs = divmod(remainder, 60)

    if lang.startswith("vi"):
        parts = []
        if hours:
            parts.append(f"{hours} giờ")
        if minutes:
            parts.append(f"{minutes} phút")
        if secs or not parts:
            parts.append(f"{secs} giây")
        return " ".join(parts)

    if lang.startswith("ja"):
        parts = []
        if hours:
            parts.append(f"{hours}時間")
        if minutes:
            parts.append(f"{minutes}分")
        if secs or not parts:
            parts.append(f"{secs}秒")
        return "".join(parts)

    parts = []
    if hours:
        parts.append(f"{hours} hour" + ("s" if hours != 1 else ""))
    if minutes:
        parts.append(f"{minutes} minute" + ("s" if minutes != 1 else ""))
    if secs or not parts:
        parts.append(f"{secs} second" + ("s" if secs != 1 else ""))
    return " ".join(parts)


class AlarmScheduler:
    """Polls stored alarms and fires them through a callback exactly once."""

    def __init__(
        self,
        db: AssistantDB,
        on_due: Callable[[dict[str, Any]], None],
        poll_interval: float = 30.0,
    ) -> None:
        self.db = db
        self.on_due = on_due
        self.poll_interval = poll_interval
        self._stop_event = threading.Event()
        self._wake_event = threading.Event()
        self._thread: Optional[threading.Thread] = None

    def start(self) -> None:
        if self._thread is not None and self._thread.is_alive():
            return
        self._stop_event.clear()
        self._wake_event.clear()
        self._thread = threading.Thread(
            target=self._run, name="victoria-alarms", daemon=True
        )
        self._thread.start()

    def notify(self) -> None:
        self._wake_event.set()

    def stop(self) -> None:
        self._stop_event.set()
        self._wake_event.set()
        if self._thread is not None:
            if self._thread is not threading.current_thread():
                self._thread.join(timeout=1.0)
            self._thread = None

    def _run(self) -> None:
        while not self._stop_event.is_set():
            self._wake_event.clear()
            now = time.time()
            try:
                pending = self.db.get_pending_alarms()
            except Exception:
                logger.warning("Failed to read pending alarms", exc_info=True)
                pending = []

            next_trigger: Optional[float] = None
            for alarm in pending:
                if self._stop_event.is_set():
                    break
                if alarm["trigger_at"] <= now:
                    if not self.db.update_alarm_status(alarm["id"], "fired"):
                        continue
                    try:
                        self.on_due(alarm)
                    except Exception:
                        logger.warning(
                            "Failed to fire alarm %s", alarm.get("id"), exc_info=True
                        )
                else:
                    if next_trigger is None or alarm["trigger_at"] < next_trigger:
                        next_trigger = alarm["trigger_at"]

            if next_trigger is not None:
                wait_s = max(0.02, min(self.poll_interval, next_trigger - time.time()))
            else:
                wait_s = self.poll_interval
            self._wake_event.wait(wait_s)
