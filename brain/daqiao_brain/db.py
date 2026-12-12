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
    def __init__(self, db_path: str | Path = "daqiao.db"):
        self.db_path = str(db_path)
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(self.db_path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        if self.db_path != ":memory:":
            self._conn.execute("PRAGMA journal_mode = WAL")
            self._conn.execute("PRAGMA synchronous = NORMAL")
            if os.path.exists(self.db_path):
                try:
                    os.chmod(self.db_path, 0o600)
                except OSError:
                    pass
        self._init_db()

    @contextmanager
    def _connect(self) -> Iterator[sqlite3.Connection]:
        with self._lock:
            if self._conn is None:
                self._conn = sqlite3.connect(self.db_path, check_same_thread=False)
                self._conn.row_factory = sqlite3.Row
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
                "Tôi là Daqiao, trợ lý ảo nhà thông minh nguồn mở.",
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

    # --- Documents ---
    def add_document(
        self, source_path: str, title: str, chunks: list[tuple[int, str, int]]
    ) -> int:
        """Store a document and its (chunk_index, content, page) tuples."""
        now = time.time()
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
        with self._connect() as conn:
            return (
                conn.execute("SELECT 1 FROM documents LIMIT 1").fetchone() is not None
            )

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
            return cur.lastrowid or 0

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
