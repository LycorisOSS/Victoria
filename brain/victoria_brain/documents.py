#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Extract plain text from documents on removable media."""

import os
import re
import shutil
import subprocess
import zipfile
from pathlib import Path
from typing import List, Optional, Tuple
from xml.etree import ElementTree

SUPPORTED_EXTENSIONS = {".pdf", ".docx", ".txt", ".md"}

CHUNK_CHARS = 900
CHUNK_OVERLAP = 120

_WORD_NS = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"


def is_supported(path: Path) -> bool:
    return path.suffix.lower() in SUPPORTED_EXTENSIONS


def _extract_pdf(path: Path) -> List[Tuple[int, str]]:
    if shutil.which("pdftotext") is None:
        raise RuntimeError("pdftotext is not installed")
    # -layout keeps table columns readable; -enc UTF-8 handles CJK text.
    proc = subprocess.run(
        ["pdftotext", "-layout", "-enc", "UTF-8", str(path), "-"],
        capture_output=True,
        timeout=120,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"pdftotext exited with {proc.returncode}: "
            f"{proc.stderr.decode('utf-8', 'replace').strip()}"
        )
    text = proc.stdout.decode("utf-8", "replace")
    # pdftotext separates pages with form feeds.
    pages = text.split("\f")
    return [(index, page) for index, page in enumerate(pages, start=1) if page.strip()]


def _extract_docx(path: Path) -> List[Tuple[int, str]]:
    with zipfile.ZipFile(path) as archive:
        with archive.open("word/document.xml") as handle:
            root = ElementTree.parse(handle).getroot()
    paragraphs = []
    for para in root.iter(f"{_WORD_NS}p"):
        text = "".join(node.text or "" for node in para.iter(f"{_WORD_NS}t"))
        if text.strip():
            paragraphs.append(text)
    return [(0, "\n".join(paragraphs))] if paragraphs else []


def _extract_text(path: Path) -> List[Tuple[int, str]]:
    return [(0, path.read_text(encoding="utf-8", errors="replace"))]


_MAX_DOCUMENT_BYTES = 20 * 1024 * 1024


def extract(path: Path) -> List[Tuple[int, str]]:
    """Return a list of (page_number, text) tuples. Page is 0 if unknown."""
    if path.stat().st_size > _MAX_DOCUMENT_BYTES:
        raise ValueError(f"Document exceeds 20 MB limit: {path.name}")
    suffix = path.suffix.lower()
    if suffix == ".pdf":
        return _extract_pdf(path)
    if suffix == ".docx":
        return _extract_docx(path)
    if suffix in {".txt", ".md"}:
        return _extract_text(path)
    raise ValueError(f"Unsupported document type: {suffix}")


def _normalize(text: str) -> str:
    text = re.sub(r"[ \t]+", " ", text)
    return "\n".join(line.strip() for line in text.splitlines())


def chunk(pages: List[Tuple[int, str]]) -> List[Tuple[int, str, int]]:
    """Split pages into overlapping chunks: (index, text, page)."""
    chunks: List[Tuple[int, str, int]] = []
    index = 0
    for page, text in pages:
        cleaned = _normalize(text)
        if not cleaned.strip():
            continue
        start = 0
        while start < len(cleaned):
            end = start + CHUNK_CHARS
            piece = cleaned[start:end]
            if piece.strip():
                chunks.append((index, piece, page))
                index += 1
            if end >= len(cleaned):
                break
            start = end - CHUNK_OVERLAP
    return chunks


def import_document(db, path: Path) -> Optional[int]:
    """Extract, chunk, and store a document. Returns its id, or None."""
    if not path.is_file() or not is_supported(path):
        return None
    pages = extract(path)
    chunks = chunk(pages)
    if not chunks:
        return None
    return db.add_document(str(path), path.name, chunks)


def import_directory(db, directory: Path, max_files: int = 20) -> List[str]:
    """Import supported documents from a directory tree. Returns titles."""
    imported = []
    for root, _dirs, files in os.walk(directory):
        for name in sorted(files):
            if len(imported) >= max_files:
                return imported
            path = Path(root) / name
            if not is_supported(path):
                continue
            if hasattr(db, "has_document_path") and db.has_document_path(str(path)):
                continue
            try:
                if import_document(db, path) is not None:
                    imported.append(path.name)
            except Exception:
                continue
    return imported
