#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import re
import sqlite3
import time
import unicodedata
from dataclasses import dataclass
from difflib import SequenceMatcher
from pathlib import Path
from typing import Optional


@dataclass
class CachedAnswer:
    answer: str
    source: str
    confidence: float
    hit_count: int


def strip_accents(text: str) -> str:
    """Fold accented unicode characters (such as Vietnamese diacritics) into ASCII base."""
    nfkd = unicodedata.normalize("NFKD", text)
    stripped = "".join(c for c in nfkd if not unicodedata.combining(c))
    return stripped.replace("đ", "d").replace("Đ", "D")


def normalize_query(query: str, strip_diacritics: bool = False) -> str:
    raw = strip_accents(query) if strip_diacritics else query
    cleaned = re.sub(r"[^\w\s]", "", raw.lower())
    return " ".join(cleaned.split())


class AssistantDB:
    def __init__(self, db_path: str | Path = "daqiao.db"):
        self.db_path = str(db_path)
        self._mem_conn: Optional[sqlite3.Connection] = None
        if self.db_path == ":memory:":
            self._mem_conn = sqlite3.connect(":memory:", check_same_thread=False)
            self._mem_conn.row_factory = sqlite3.Row
        self._init_db()

    def _connect(self) -> sqlite3.Connection:
        if self._mem_conn is not None:
            return self._mem_conn
        conn = sqlite3.connect(self.db_path)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA journal_mode = WAL")
        conn.execute("PRAGMA synchronous = NORMAL")
        return conn

    def _init_db(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS question_cache (
                    normalized_query TEXT PRIMARY KEY,
                    raw_query TEXT NOT NULL,
                    answer TEXT NOT NULL,
                    source TEXT NOT NULL,
                    confidence REAL DEFAULT 1.0,
                    hit_count INTEGER DEFAULT 0,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS conversation_history (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    session_id TEXT NOT NULL,
                    role TEXT NOT NULL,
                    content TEXT NOT NULL,
                    created_at REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_conv_session
                ON conversation_history(session_id, created_at);

                CREATE TABLE IF NOT EXISTS settings (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL,
                    updated_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS alarms (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    label TEXT NOT NULL,
                    trigger_at REAL NOT NULL,
                    recurrence TEXT,
                    status TEXT NOT NULL DEFAULT 'pending',
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_alarms_pending
                ON alarms(status, trigger_at);

                CREATE TABLE IF NOT EXISTS offline_knowledge (
                    pattern TEXT PRIMARY KEY,
                    answer TEXT NOT NULL,
                    category TEXT DEFAULT 'general',
                    created_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS notes (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    content TEXT NOT NULL,
                    reminder_at REAL,
                    status TEXT NOT NULL DEFAULT 'active',
                    created_at REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_notes_status
                ON notes(status, created_at);
                """
            )

        # Seed initial default offline responses
        seeds = [
            (
                "who are you",
                "I am Daqiao, your open modular voice assistant.",
                "identity",
            ),
            ("who made you", "I was created by LycorisOSS.", "identity"),
            ("what is your name", "My name is Daqiao.", "identity"),
            (
                "what can you do",
                "I can answer questions, check the time, set timers, take notes, and run local skills.",
                "capabilities",
            ),
            (
                "help",
                "Ask questions, set timers, take notes, or check system status.",
                "general",
            ),
        ]
        now = time.time()
        with self._connect() as conn:
            conn.executemany(
                """
                INSERT OR IGNORE INTO offline_knowledge (pattern, answer, category, created_at)
                VALUES (?, ?, ?, ?)
                """,
                [(p, a, c, now) for p, a, c in seeds],
            )

    def get_cached_answer(
        self,
        query: str,
        fuzzy: bool = True,
        similarity_threshold: float = 0.85,
    ) -> Optional[CachedAnswer]:
        normalized = normalize_query(query)
        if not normalized:
            return None

        with self._connect() as conn:
            row = conn.execute(
                """
                SELECT normalized_query, answer, source, confidence, hit_count
                FROM question_cache
                WHERE normalized_query = ?
                """,
                (normalized,),
            ).fetchone()

            if row:
                conn.execute(
                    """
                    UPDATE question_cache
                    SET hit_count = hit_count + 1, updated_at = ?
                    WHERE normalized_query = ?
                    """,
                    (time.time(), normalized),
                )
                return CachedAnswer(
                    answer=row["answer"],
                    source=row["source"],
                    confidence=row["confidence"],
                    hit_count=row["hit_count"] + 1,
                )

            if not fuzzy:
                return None

            rows = conn.execute(
                """
                SELECT normalized_query, answer, source, confidence, hit_count
                FROM question_cache
                """
            ).fetchall()

            if not rows:
                return None

            folded_query = normalize_query(query, strip_diacritics=True)

            # Pass 1: Accent-folded exact match
            for r in rows:
                if (
                    normalize_query(r["normalized_query"], strip_diacritics=True)
                    == folded_query
                ):
                    matched_key = r["normalized_query"]
                    conn.execute(
                        """
                        UPDATE question_cache
                        SET hit_count = hit_count + 1, updated_at = ?
                        WHERE normalized_query = ?
                        """,
                        (time.time(), matched_key),
                    )
                    return CachedAnswer(
                        answer=r["answer"],
                        source=r["source"],
                        confidence=r["confidence"],
                        hit_count=r["hit_count"] + 1,
                    )

            # Pass 2: Fuzzy similarity match via SequenceMatcher
            best_row = None
            highest_ratio = 0.0

            for r in rows:
                cached_norm = r["normalized_query"]
                ratio_raw = SequenceMatcher(None, normalized, cached_norm).ratio()
                ratio_folded = SequenceMatcher(
                    None,
                    folded_query,
                    normalize_query(cached_norm, strip_diacritics=True),
                ).ratio()
                ratio = max(ratio_raw, ratio_folded)

                if ratio >= similarity_threshold and ratio > highest_ratio:
                    highest_ratio = ratio
                    best_row = r

            if best_row:
                matched_key = best_row["normalized_query"]
                conn.execute(
                    """
                    UPDATE question_cache
                    SET hit_count = hit_count + 1, updated_at = ?
                    WHERE normalized_query = ?
                    """,
                    (time.time(), matched_key),
                )
                return CachedAnswer(
                    answer=best_row["answer"],
                    source=best_row["source"],
                    confidence=best_row["confidence"],
                    hit_count=best_row["hit_count"] + 1,
                )

        return None

    def cache_answer(
        self,
        query: str,
        answer: str,
        source: str = "cache",
        confidence: float = 1.0,
    ) -> None:
        normalized = normalize_query(query)
        if not normalized:
            return

        now = time.time()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO question_cache (
                    normalized_query, raw_query, answer, source,
                    confidence, hit_count, created_at, updated_at
                )
                VALUES (?, ?, ?, ?, ?, 0, ?, ?)
                ON CONFLICT(normalized_query) DO UPDATE SET
                    answer = excluded.answer,
                    source = excluded.source,
                    confidence = excluded.confidence,
                    updated_at = excluded.updated_at
                """,
                (normalized, query, answer, source, confidence, now, now),
            )

    def log_message(self, session_id: str, role: str, content: str) -> None:
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO conversation_history (session_id, role, content, created_at)
                VALUES (?, ?, ?, ?)
                """,
                (session_id, role, content, time.time()),
            )

    def get_recent_history(self, session_id: str, limit: int = 10) -> list[dict]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT role, content, created_at
                FROM conversation_history
                WHERE session_id = ?
                ORDER BY id DESC
                LIMIT ?
                """,
                (session_id, limit),
            ).fetchall()
            return [dict(r) for r in reversed(rows)]

    # --- Settings ---
    def get_setting(self, key: str, default: Optional[str] = None) -> Optional[str]:
        with self._connect() as conn:
            row = conn.execute(
                "SELECT value FROM settings WHERE key = ?", (key,)
            ).fetchone()
            return row["value"] if row else default

    def set_setting(self, key: str, value: str) -> None:
        now = time.time()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO settings (key, value, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET
                    value = excluded.value,
                    updated_at = excluded.updated_at
                """,
                (key, value, now),
            )

    def get_all_settings(self) -> dict[str, str]:
        with self._connect() as conn:
            rows = conn.execute("SELECT key, value FROM settings").fetchall()
            return {r["key"]: r["value"] for r in rows}

    # --- Alarms & Timers ---
    def add_alarm(
        self, label: str, trigger_at: float, recurrence: Optional[str] = None
    ) -> int:
        now = time.time()
        with self._connect() as conn:
            cursor = conn.execute(
                """
                INSERT INTO alarms (label, trigger_at, recurrence, status, created_at, updated_at)
                VALUES (?, ?, ?, 'pending', ?, ?)
                """,
                (label, trigger_at, recurrence, now, now),
            )
            return cursor.lastrowid or 0

    def get_pending_alarms(self, due_before: Optional[float] = None) -> list[dict]:
        with self._connect() as conn:
            if due_before is not None:
                rows = conn.execute(
                    """
                    SELECT id, label, trigger_at, recurrence, status, created_at
                    FROM alarms
                    WHERE status = 'pending' AND trigger_at <= ?
                    ORDER BY trigger_at ASC
                    """,
                    (due_before,),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT id, label, trigger_at, recurrence, status, created_at
                    FROM alarms
                    WHERE status = 'pending'
                    ORDER BY trigger_at ASC
                    """
                ).fetchall()
            return [dict(r) for r in rows]

    def update_alarm_status(self, alarm_id: int, status: str) -> bool:
        now = time.time()
        with self._connect() as conn:
            cursor = conn.execute(
                """
                UPDATE alarms
                SET status = ?, updated_at = ?
                WHERE id = ?
                """,
                (status, now, alarm_id),
            )
            return cursor.rowcount > 0

    def delete_alarm(self, alarm_id: int) -> bool:
        with self._connect() as conn:
            cursor = conn.execute("DELETE FROM alarms WHERE id = ?", (alarm_id,))
            return cursor.rowcount > 0

    # --- Offline Knowledge ---
    def add_offline_knowledge(
        self, pattern: str, answer: str, category: str = "general"
    ) -> None:
        normalized = normalize_query(pattern)
        if not normalized:
            return
        now = time.time()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO offline_knowledge (pattern, answer, category, created_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(pattern) DO UPDATE SET
                    answer = excluded.answer,
                    category = excluded.category
                """,
                (normalized, answer, category, now),
            )

    def get_offline_knowledge(self, query: str) -> Optional[str]:
        normalized = normalize_query(query)
        if not normalized:
            return None
        folded = normalize_query(query, strip_diacritics=True)
        with self._connect() as conn:
            row = conn.execute(
                "SELECT answer FROM offline_knowledge WHERE pattern = ?",
                (normalized,),
            ).fetchone()
            if row:
                return row["answer"]

            rows = conn.execute(
                "SELECT pattern, answer FROM offline_knowledge"
            ).fetchall()

            # First check exact accent-folded pattern match
            for r in rows:
                p = r["pattern"]
                if normalize_query(p, strip_diacritics=True) == folded:
                    return r["answer"]

            # Substring matches (both normalized and folded)
            for r in rows:
                p = r["pattern"]
                p_folded = normalize_query(p, strip_diacritics=True)
                if p in normalized or (p_folded and p_folded in folded):
                    return r["answer"]
        return None

    # --- Notes & Reminders ---
    def add_note(self, content: str, reminder_at: Optional[float] = None) -> int:
        now = time.time()
        with self._connect() as conn:
            cursor = conn.execute(
                """
                INSERT INTO notes (content, reminder_at, status, created_at)
                VALUES (?, ?, 'active', ?)
                """,
                (content.strip(), reminder_at, now),
            )
            return cursor.lastrowid or 0

    def get_active_notes(self, limit: int = 20) -> list[dict]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT id, content, reminder_at, status, created_at
                FROM notes
                WHERE status = 'active'
                ORDER BY id DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
            return [dict(r) for r in rows]

    def update_note_status(self, note_id: int, status: str) -> bool:
        with self._connect() as conn:
            cursor = conn.execute(
                "UPDATE notes SET status = ? WHERE id = ?", (status, note_id)
            )
            return cursor.rowcount > 0

    def delete_note(self, note_id: int) -> bool:
        with self._connect() as conn:
            cursor = conn.execute("DELETE FROM notes WHERE id = ?", (note_id,))
            return cursor.rowcount > 0
