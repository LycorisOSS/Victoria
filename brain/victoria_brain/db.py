#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import os
import re
import sqlite3
import threading
import time
import unicodedata
from contextlib import contextmanager
from dataclasses import dataclass
from difflib import SequenceMatcher
from pathlib import Path
from typing import Any, Dict, Iterator, List, Optional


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
    def __init__(self, db_path: str | Path = "victoria.db"):
        self.db_path = str(db_path)
        self._lock = threading.RLock()
        self._offline_cache: Optional[list[tuple[str, str, str]]] = None
        self._has_docs_cache: Optional[bool] = None
        self._conn = sqlite3.connect(self.db_path, check_same_thread=False)
        self._configure_conn(self._conn)
        if self.db_path != ":memory:" and os.path.exists(self.db_path):
            try:
                os.chmod(self.db_path, 0o600)
            except OSError:
                pass
        self._init_db()

    def _configure_conn(self, conn: sqlite3.Connection) -> None:
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA busy_timeout = 5000")
        conn.execute("PRAGMA foreign_keys = ON")
        if self.db_path != ":memory:":
            conn.execute("PRAGMA journal_mode = WAL")
            conn.execute("PRAGMA synchronous = NORMAL")

    @contextmanager
    def _connect(self) -> Iterator[sqlite3.Connection]:
        with self._lock:
            if self._conn is None:
                self._conn = sqlite3.connect(self.db_path, check_same_thread=False)
                self._configure_conn(self._conn)
            with self._conn:
                yield self._conn

    def close(self) -> None:
        with self._lock:
            if self._conn:
                try:
                    self._conn.close()
                except sqlite3.Error:
                    pass
                self._conn = None
            self._conn = None

    def __del__(self) -> None:
        self.close()

    def __enter__(self) -> "AssistantDB":
        return self

    def __exit__(self, exc_type: Any, exc_val: Any, exc_tb: Any) -> None:
        self.close()

    def _init_db(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS question_cache (
                    normalized_query TEXT PRIMARY KEY,
                    folded_query TEXT NOT NULL DEFAULT '',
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

                CREATE INDEX IF NOT EXISTS idx_conv_session_id
                ON conversation_history(session_id, id DESC);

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

                CREATE TABLE IF NOT EXISTS smarthome_devices (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    device_type TEXT NOT NULL,
                    state TEXT NOT NULL,
                    room TEXT NOT NULL,
                    attributes_json TEXT NOT NULL DEFAULT '{}',
                    updated_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS smarthome_events (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    device_id TEXT NOT NULL,
                    action TEXT NOT NULL,
                    source TEXT NOT NULL,
                    created_at REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_smarthome_events_time
                ON smarthome_events(created_at DESC);

                CREATE TABLE IF NOT EXISTS documents (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    source_path TEXT NOT NULL,
                    title TEXT NOT NULL,
                    page_count INTEGER DEFAULT 0,
                    created_at REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS document_chunks (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    document_id INTEGER NOT NULL,
                    chunk_index INTEGER NOT NULL,
                    content TEXT NOT NULL,
                    page INTEGER DEFAULT 0,
                    FOREIGN KEY(document_id) REFERENCES documents(id) ON DELETE CASCADE
                );

                CREATE INDEX IF NOT EXISTS idx_document_chunks_doc
                ON document_chunks(document_id, chunk_index);
                """
            )
            try:
                conn.execute(
                    "CREATE VIRTUAL TABLE IF NOT EXISTS document_chunks_fts "
                    "USING fts5(content, tokenize='unicode61 remove_diacritics 2')"
                )
            except sqlite3.OperationalError:
                pass
            cols = {
                r["name"]
                for r in conn.execute("PRAGMA table_info(question_cache)").fetchall()
            }
            if "folded_query" not in cols:
                conn.execute(
                    "ALTER TABLE question_cache ADD COLUMN folded_query TEXT NOT NULL DEFAULT ''"
                )
            conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_cache_folded ON question_cache(folded_query)"
            )
            missing_folded = conn.execute(
                "SELECT normalized_query FROM question_cache WHERE folded_query = ''"
            ).fetchall()
            if missing_folded:
                conn.executemany(
                    "UPDATE question_cache SET folded_query = ? WHERE normalized_query = ?",
                    [
                        (
                            normalize_query(
                                r["normalized_query"], strip_diacritics=True
                            ),
                            r["normalized_query"],
                        )
                        for r in missing_folded
                    ],
                )

        # Seed initial default offline responses
        seeds = [
            (
                "who are you",
                "I am Victoria, your open modular voice assistant.",
                "identity",
            ),
            ("who made you", "I was created by LycorisOSS.", "identity"),
            ("what is your name", "My name is Victoria.", "identity"),
            (
                "what can you do",
                "I can answer questions, check the time, set timers, take notes, and control smart home devices.",
                "capabilities",
            ),
            (
                "help",
                "Ask questions, set timers, take notes, control smart home devices, or play music.",
                "general",
            ),
            (
                "ban la ai",
                "Tôi là Victoria, trợ lý ảo nhà thông minh nguồn mở.",
                "identity",
            ),
            (
                "ai tao ra ban",
                "Tôi được phát triển bởi Vũ Tuấn Anh trong đề tài nghiên cứu tốt nghiệp.",
                "identity",
            ),
            (
                "ban co the lam gi",
                "Tôi có thể điều khiển thiết bị nhà thông minh, phát nhạc, hẹn giờ, và trả lời câu hỏi.",
                "capabilities",
            ),
            (
                "giup do",
                "Bạn có thể yêu cầu bật tắt đèn, kiểm tra nhiệt độ, phát nhạc, hoặc xem giờ.",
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

        folded_query = normalize_query(query, strip_diacritics=True)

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

            row = conn.execute(
                """
                SELECT normalized_query, answer, source, confidence, hit_count
                FROM question_cache
                WHERE folded_query = ?
                LIMIT 1
                """,
                (folded_query,),
            ).fetchone()
            if row:
                matched_key = row["normalized_query"]
                conn.execute(
                    """
                    UPDATE question_cache
                    SET hit_count = hit_count + 1, updated_at = ?
                    WHERE normalized_query = ?
                    """,
                    (time.time(), matched_key),
                )
                return CachedAnswer(
                    answer=row["answer"],
                    source=row["source"],
                    confidence=row["confidence"],
                    hit_count=row["hit_count"] + 1,
                )

            candidates = conn.execute(
                """
                SELECT normalized_query, folded_query
                FROM question_cache
                ORDER BY hit_count DESC, updated_at DESC
                LIMIT 200
                """
            ).fetchall()
            candidate_pairs = [
                (r["normalized_query"], r["folded_query"]) for r in candidates
            ]

        if not candidate_pairs:
            return None

        best_key: Optional[str] = None
        highest_ratio = 0.0
        len_norm = len(normalized)
        len_fold = len(folded_query)

        for cached_norm, cached_fold in candidate_pairs:
            if not cached_fold:
                cached_fold = normalize_query(cached_norm, strip_diacritics=True)
            len_cn = len(cached_norm)
            if len_norm and len_cn:
                ratio_bound = min(len_norm, len_cn) / max(len_norm, len_cn)
                if ratio_bound < similarity_threshold * 0.8:
                    continue
            sm_raw = SequenceMatcher(None, normalized, cached_norm)
            if sm_raw.quick_ratio() >= similarity_threshold:
                ratio_raw = sm_raw.ratio()
            else:
                ratio_raw = 0.0
            ratio_folded = 0.0
            if len_fold and len(cached_fold):
                sm_fold = SequenceMatcher(None, folded_query, cached_fold)
                if sm_fold.quick_ratio() >= similarity_threshold:
                    ratio_folded = sm_fold.ratio()
            ratio = max(ratio_raw, ratio_folded)
            if ratio >= similarity_threshold and ratio > highest_ratio:
                highest_ratio = ratio
                best_key = cached_norm

        if best_key is None:
            return None

        with self._connect() as conn:
            best_row = conn.execute(
                """
                SELECT normalized_query, answer, source, confidence, hit_count
                FROM question_cache
                WHERE normalized_query = ?
                """,
                (best_key,),
            ).fetchone()
            if best_row:
                conn.execute(
                    """
                    UPDATE question_cache
                    SET hit_count = hit_count + 1, updated_at = ?
                    WHERE normalized_query = ?
                    """,
                    (time.time(), best_key),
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
        folded = normalize_query(query, strip_diacritics=True)

        now = time.time()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO question_cache (
                    normalized_query, folded_query, raw_query, answer, source,
                    confidence, hit_count, created_at, updated_at
                )
                VALUES (?, ?, ?, ?, ?, ?, 0, ?, ?)
                ON CONFLICT(normalized_query) DO UPDATE SET
                    folded_query = excluded.folded_query,
                    answer = excluded.answer,
                    source = excluded.source,
                    confidence = excluded.confidence,
                    updated_at = excluded.updated_at
                """,
                (normalized, folded, query, answer, source, confidence, now, now),
            )
            conn.execute(
                """
                DELETE FROM question_cache
                WHERE normalized_query NOT IN (
                    SELECT normalized_query FROM question_cache
                    ORDER BY hit_count DESC, updated_at DESC
                    LIMIT 500
                )
                """
            )

    def clear_answer_cache(self) -> None:
        with self._connect() as conn:
            conn.execute("DELETE FROM question_cache")

    def log_message(self, session_id: str, role: str, content: str) -> None:
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO conversation_history (session_id, role, content, created_at)
                VALUES (?, ?, ?, ?)
                """,
                (session_id, role, content, time.time()),
            )

    def log_turn(self, session_id: str, user_text: str, assistant_text: str) -> None:
        now = time.time()
        with self._connect() as conn:
            conn.executemany(
                """
                INSERT INTO conversation_history (session_id, role, content, created_at)
                VALUES (?, ?, ?, ?)
                """,
                [
                    (session_id, "user", user_text, now),
                    (session_id, "assistant", assistant_text, now),
                ],
            )
            conn.execute(
                """
                DELETE FROM conversation_history
                WHERE session_id = ? AND id NOT IN (
                    SELECT id FROM conversation_history
                    WHERE session_id = ?
                    ORDER BY id DESC
                    LIMIT 500
                )
                """,
                (session_id, session_id),
            )

    def get_recent_history(
        self,
        session_id: str,
        limit: int = 10,
        max_age_seconds: Optional[int] = None,
    ) -> list[dict]:
        with self._connect() as conn:
            if max_age_seconds is not None and max_age_seconds > 0:
                cutoff = time.time() - int(max_age_seconds)
                rows = conn.execute(
                    """
                    SELECT role, content, created_at
                    FROM conversation_history
                    WHERE session_id = ?
                      AND created_at >= ?
                    ORDER BY id DESC
                    LIMIT ?
                    """,
                    (session_id, cutoff, limit),
                ).fetchall()
            else:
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
            self._offline_cache = None

    def get_offline_knowledge(self, query: str) -> Optional[str]:
        normalized = normalize_query(query)
        if not normalized:
            return None
        folded = normalize_query(query, strip_diacritics=True)
        with self._lock:
            entries = self._offline_cache
            if entries is None:
                with self._connect() as conn:
                    rows = conn.execute(
                        "SELECT pattern, answer FROM offline_knowledge"
                    ).fetchall()
                entries = [
                    (
                        r["pattern"],
                        normalize_query(r["pattern"], strip_diacritics=True),
                        r["answer"],
                    )
                    for r in rows
                ]
                self._offline_cache = entries

        for p, p_folded, answer in entries:
            if p == normalized or (p_folded and p_folded == folded):
                return answer
        for p, p_folded, answer in entries:
            if p in normalized or (p_folded and p_folded in folded):
                return answer
        return None

    # --- Documents ---
    def add_document(
        self, source_path: str, title: str, chunks: list[tuple[int, str, int]]
    ) -> int:
        """Store a document and its (chunk_index, content, page) tuples."""
        now = time.time()
        self._has_docs_cache = True
        with self._connect() as conn:
            cursor = conn.execute(
                """
                INSERT INTO documents (source_path, title, page_count, created_at)
                VALUES (?, ?, ?, ?)
                """,
                (
                    source_path,
                    title,
                    max((page for _, _, page in chunks), default=0),
                    now,
                ),
            )
            doc_id = cursor.lastrowid or 0
            for chunk_index, content, page in chunks:
                row = conn.execute(
                    """
                    INSERT INTO document_chunks (document_id, chunk_index, content, page)
                    VALUES (?, ?, ?, ?)
                    """,
                    (doc_id, chunk_index, content, page),
                ).lastrowid
                try:
                    conn.execute(
                        "INSERT INTO document_chunks_fts (rowid, content) VALUES (?, ?)",
                        (row, content),
                    )
                except sqlite3.OperationalError:
                    pass
            return doc_id

    def list_documents(self, limit: int = 20) -> list[dict]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT id, title, source_path, page_count, created_at
                FROM documents ORDER BY id DESC LIMIT ?
                """,
                (limit,),
            ).fetchall()
        return [dict(r) for r in rows]

    def get_document_content(self, doc_id: int) -> Optional[dict]:
        """Return document metadata and extracted pages for the viewer."""
        with self._connect() as conn:
            doc = conn.execute(
                """
                SELECT id, title, source_path, page_count, created_at
                FROM documents WHERE id = ?
                """,
                (doc_id,),
            ).fetchone()
            if doc is None:
                return None
            rows = conn.execute(
                """
                SELECT chunk_index, content, page
                FROM document_chunks
                WHERE document_id = ?
                ORDER BY chunk_index ASC
                """,
                (doc_id,),
            ).fetchall()
        pages_map: dict[int, list[str]] = {}
        for row in rows:
            page_num = int(row["page"] or 0)
            pages_map.setdefault(page_num, []).append(row["content"])
        pages = [
            {"page": page_num, "text": "\n\n".join(parts)}
            for page_num, parts in pages_map.items()
        ]
        return {
            "id": int(doc["id"]),
            "title": doc["title"],
            "source_path": doc["source_path"],
            "pages": pages,
        }

    def has_document_path(self, source_path: str) -> bool:
        with self._connect() as conn:
            return (
                conn.execute(
                    "SELECT 1 FROM documents WHERE source_path = ? LIMIT 1",
                    (source_path,),
                ).fetchone()
                is not None
            )

    def has_documents(self) -> bool:
        with self._lock:
            if self._has_docs_cache is not None:
                return self._has_docs_cache
            with self._connect() as conn:
                has_docs = (
                    conn.execute("SELECT 1 FROM documents LIMIT 1").fetchone()
                    is not None
                )
            self._has_docs_cache = has_docs
            return has_docs

    def search_documents(
        self,
        query: str,
        limit: int = 3,
        document_title: Optional[str] = None,
    ) -> list[dict]:
        """Keyword search over document chunks. Returns best matches first."""
        terms = [t for t in normalize_query(query).split() if len(t) > 2]
        title_filter = (document_title or "").strip().lower()
        with self._connect() as conn:
            if not terms:
                if not title_filter:
                    return []
                rows = conn.execute(
                    """
                    SELECT c.content, c.page, d.title, d.source_path
                    FROM document_chunks c
                    JOIN documents d ON d.id = c.document_id
                    WHERE LOWER(d.title) LIKE ?
                    ORDER BY c.chunk_index ASC
                    LIMIT ?
                    """,
                    (f"%{title_filter}%", limit),
                ).fetchall()
                return [dict(r) for r in rows]

            # Prefix-match each term so "refund" also hits "refunds"; FTS ranks the
            # rows, so the best chunk still comes first.
            match = " OR ".join(f'"{t.replace(chr(34), "")}"*' for t in terms)
            try:
                if title_filter:
                    rows = conn.execute(
                        """
                        SELECT c.content, c.page, d.title, d.source_path
                        FROM document_chunks_fts f
                        JOIN document_chunks c ON c.id = f.rowid
                        JOIN documents d ON d.id = c.document_id
                        WHERE document_chunks_fts MATCH ?
                          AND LOWER(d.title) LIKE ?
                        ORDER BY rank
                        LIMIT ?
                        """,
                        (match, f"%{title_filter}%", limit),
                    ).fetchall()
                else:
                    rows = conn.execute(
                        """
                        SELECT c.content, c.page, d.title, d.source_path
                        FROM document_chunks_fts f
                        JOIN document_chunks c ON c.id = f.rowid
                        JOIN documents d ON d.id = c.document_id
                        WHERE document_chunks_fts MATCH ?
                        ORDER BY rank
                        LIMIT ?
                        """,
                        (match, limit),
                    ).fetchall()
            except sqlite3.OperationalError:
                return []
        return [dict(r) for r in rows]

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

    # --- Smart Home Devices & Events ---
    def upsert_device(
        self,
        device_id: str,
        name: str,
        device_type: str,
        state: str,
        room: str = "general",
        attributes: Optional[Dict[str, Any]] = None,
    ) -> None:
        now = time.time()
        attrs_str = json.dumps(attributes or {})
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO smarthome_devices (id, name, device_type, state, room, attributes_json, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    device_type = excluded.device_type,
                    state = excluded.state,
                    room = excluded.room,
                    attributes_json = excluded.attributes_json,
                    updated_at = excluded.updated_at
                """,
                (device_id, name, device_type, state, room, attrs_str, now),
            )

    def upsert_devices(self, devices: List[Dict[str, Any]]) -> None:
        if not devices:
            return
        now = time.time()
        rows = [
            (
                d["device_id"],
                d["name"],
                d["device_type"],
                d["state"],
                d.get("room", "general"),
                json.dumps(d.get("attributes") or {}),
                now,
            )
            for d in devices
        ]
        with self._connect() as conn:
            conn.executemany(
                """
                INSERT INTO smarthome_devices (id, name, device_type, state, room, attributes_json, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    device_type = excluded.device_type,
                    state = excluded.state,
                    room = excluded.room,
                    attributes_json = excluded.attributes_json,
                    updated_at = excluded.updated_at
                """,
                rows,
            )

    def get_device(self, device_id: str) -> Optional[dict]:
        with self._connect() as conn:
            row = conn.execute(
                """
                SELECT id, name, device_type, state, room, attributes_json, updated_at
                FROM smarthome_devices
                WHERE id = ?
                """,
                (device_id,),
            ).fetchone()
            if not row:
                return None
            res = dict(row)
            try:
                res["attributes"] = json.loads(res.pop("attributes_json", "{}"))
            except Exception:
                res["attributes"] = {}
            return res

    def list_devices(
        self, room: Optional[str] = None, device_type: Optional[str] = None
    ) -> List[dict]:
        with self._connect() as conn:
            query = "SELECT id, name, device_type, state, room, attributes_json, updated_at FROM smarthome_devices WHERE 1=1"
            params: list[Any] = []
            if room:
                query += " AND room = ?"
                params.append(room)
            if device_type:
                query += " AND device_type = ?"
                params.append(device_type)
            query += " ORDER BY room ASC, name ASC"
            rows = conn.execute(query, tuple(params)).fetchall()
            results = []
            for r in rows:
                item = dict(r)
                try:
                    item["attributes"] = json.loads(item.pop("attributes_json", "{}"))
                except Exception:
                    item["attributes"] = {}
                results.append(item)
            return results

    def log_smarthome_event(
        self, device_id: str, action: str, source: str = "voice"
    ) -> int:
        now = time.time()
        with self._connect() as conn:
            cur = conn.execute(
                """
                INSERT INTO smarthome_events (device_id, action, source, created_at)
                VALUES (?, ?, ?, ?)
                """,
                (device_id, action, source, now),
            )
            row_id = cur.lastrowid or 0
            conn.execute(
                """
                DELETE FROM smarthome_events
                WHERE id NOT IN (
                    SELECT id FROM smarthome_events
                    ORDER BY id DESC
                    LIMIT 500
                )
                """
            )
            return row_id

    def get_recent_smarthome_events(self, limit: int = 20) -> List[dict]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT id, device_id, action, source, created_at
                FROM smarthome_events
                ORDER BY id DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
            return [dict(r) for r in rows]
