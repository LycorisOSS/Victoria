#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import re
import sqlite3
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Optional


@dataclass
class CachedAnswer:
    answer: str
    source: str
    confidence: float
    hit_count: int


def normalize_query(query: str) -> str:
    cleaned = re.sub(r"[^\w\s]", "", query.lower())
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
                """
            )

    def get_cached_answer(self, query: str) -> Optional[CachedAnswer]:
        normalized = normalize_query(query)
        if not normalized:
            return None

        with self._connect() as conn:
            row = conn.execute(
                """
                SELECT answer, source, confidence, hit_count 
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
