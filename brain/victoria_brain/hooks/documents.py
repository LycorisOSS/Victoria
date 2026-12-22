#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Retrieval hook that feeds document excerpts into the LLM context."""

import os
import re
from typing import Any, Optional

from .base import BaseHook, HookResult

IMPORT_TRIGGERS = (
    "import document",
    "import documents",
    "import file",
    "analyze document",
    "read the document",
    "read my document",
    "read the file",
    "nhập tài liệu",
    "đọc tài liệu",
)

LIST_TRIGGERS = (
    "list documents",
    "which documents",
    "what documents",
    "danh sách tài liệu",
)

# Questions that should consult imported documents before the LLM answers.
QUESTION_HINTS = (
    "document",
    "file",
    "pdf",
    "docx",
    "review",
    "summarize",
    "summary",
    "tài liệu",
    "văn bản",
    "tóm tắt",
    "xem lại",
    "according to",
    "in the report",
    "the contract",
    "the manual",
)


class DocumentHook(BaseHook):
    """Exposes imported documents to the assistant.

    Import and list requests are answered directly. Questions that reference a
    document return no response but attach excerpts to the context so the
    engine can answer from them.
    """

    def __init__(self, db: Any = None):
        self.db = db

    @property
    def name(self) -> str:
        return "documents"

    def can_handle(self, query: str) -> bool:
        if self.db is None:
            return False
        q = query.lower()
        if any(t in q for t in IMPORT_TRIGGERS + LIST_TRIGGERS):
            return True
        if not self.db.has_documents():
            return False
        return any(t in q for t in QUESTION_HINTS) or self._has_search_terms(query)

    @staticmethod
    def _has_search_terms(query: str) -> bool:
        return len(re.findall(r"\w{4,}", query)) >= 2

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        db = self.db or context.get("db")
        if db is None:
            return HookResult(handled=False)

        q = query.lower()
        if any(t in q for t in LIST_TRIGGERS):
            docs = db.list_documents(limit=10)
            if not docs:
                return HookResult(
                    handled=True,
                    response="No documents have been imported yet.",
                )
            titles = "; ".join(doc["title"] for doc in docs)
            return HookResult(
                handled=True,
                response=f"Imported documents: {titles}",
            )

        if any(t in q for t in IMPORT_TRIGGERS):
            imported = context.get("import_usb")
            if imported is None:
                from pathlib import Path

                from ..documents import import_directory

                usb_root = Path("/run/victoria/usb")
                if usb_root.is_dir():
                    imported = import_directory(db, usb_root)
            if not imported:
                return HookResult(
                    handled=True,
                    response="No document was found on the connected USB drive.",
                )
            titles = "; ".join(imported)
            return HookResult(
                handled=True,
                response=f"Imported {len(imported)} document(s): {titles}",
            )

        target_title = self._extract_target_title(query, db)
        matches = db.search_documents(query, limit=3, document_title=target_title)
        if not matches and target_title:
            matches = db.search_documents("", limit=3, document_title=target_title)
        if not matches:
            return HookResult(handled=False)

        excerpts = []
        for match in matches:
            label = match["title"]
            if match["page"]:
                label += f" p.{match['page']}"
            excerpts.append(f"[{label}] {match['content']}")
        context["documents"] = "\n\n".join(excerpts)
        # Not handled: the engine answers from the injected excerpts.
        return HookResult(handled=False)

    @staticmethod
    def _extract_target_title(query: str, db: Any) -> Optional[str]:
        q_lower = query.lower()
        for doc in db.list_documents(limit=20):
            title = str(doc.get("title", "")).strip()
            if not title:
                continue
            stem = os.path.splitext(title)[0].lower()
            if title.lower() in q_lower or (len(stem) >= 3 and stem in q_lower):
                return title
        m = re.search(r"([\w.\-]+\.(?:pdf|docx|txt|md))\b", query, re.IGNORECASE)
        if m:
            return m.group(1).strip()
        return None
