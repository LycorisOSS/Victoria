#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import zipfile
from pathlib import Path

from victoria_brain.db import AssistantDB
from victoria_brain.documents import (
    chunk,
    extract,
    import_directory,
    import_document,
    is_supported,
)
from victoria_brain.engine import AssistantEngine
from victoria_brain.hooks import HookRegistry
from victoria_brain.hooks.documents import DocumentHook
from victoria_brain.llm import MultiProviderRouter, OllamaProvider


def write_docx(path: Path, paragraphs):
    ns = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    body = "".join(f"<w:p><w:r><w:t>{text}</w:t></w:r></w:p>" for text in paragraphs)
    xml = (
        f'<?xml version="1.0" encoding="UTF-8"?>'
        f'<w:document xmlns:w="{ns}"><w:body>{body}</w:body></w:document>'
    )
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("word/document.xml", xml)


def test_supported_extensions():
    assert is_supported(Path("a.pdf"))
    assert is_supported(Path("a.DOCX"))
    assert not is_supported(Path("a.exe"))


def test_extract_docx(tmp_path):
    path = tmp_path / "report.docx"
    write_docx(path, ["First paragraph.", "Second paragraph."])
    pages = extract(path)
    assert pages[0][1] == "First paragraph.\nSecond paragraph."


def test_chunk_overlaps_and_indexes():
    text = "a" * 500 + "\n" + "b" * 1500
    chunks = chunk([(1, text)])
    assert len(chunks) > 1
    assert [c[0] for c in chunks] == list(range(len(chunks)))
    assert all(len(c[1]) <= 900 for c in chunks)
    # Overlap means consecutive chunks share text.
    assert chunks[0][1][-120:] == chunks[1][1][:120]


def test_import_and_search(tmp_path):
    db = AssistantDB(":memory:")
    path = tmp_path / "manual.txt"
    path.write_text(
        "The warranty period for the heating element is three years.", "utf-8"
    )
    assert import_document(db, path) is not None
    assert db.has_documents()

    hits = db.search_documents("how long is the warranty")
    assert hits
    assert "three years" in hits[0]["content"]


def test_search_without_documents():
    db = AssistantDB(":memory:")
    assert db.search_documents("anything") == []


def test_import_directory_skips_unsupported(tmp_path):
    db = AssistantDB(":memory:")
    (tmp_path / "notes.txt").write_text("Boiler service every spring.", "utf-8")
    (tmp_path / "firmware.bin").write_bytes(b"\x00\x01")
    imported = import_directory(db, tmp_path)
    assert imported == ["notes.txt"]


def test_hook_injects_excerpts():
    db = AssistantDB(":memory:")
    db.add_document("/tmp/x.txt", "x.txt", [(0, "Boiler service every spring.", 0)])
    hook = DocumentHook(db=db)
    context = {}
    result = hook.execute("when should the boiler be serviced", context)
    assert result.handled is False
    assert "Boiler service" in context["documents"]


def test_hook_lists_documents():
    db = AssistantDB(":memory:")
    db.add_document("/tmp/x.txt", "x.txt", [(0, "content", 0)])
    result = DocumentHook(db=db).execute("list documents", {})
    assert result.handled is True
    assert "x.txt" in result.response


def test_dispatch_preserves_caller_context():
    registry = HookRegistry()
    registry.register(DocumentHook(db=AssistantDB(":memory:")))
    context = {}
    registry.dispatch("hello", context)
    # A hook that writes context must be able to do so through an empty dict.
    assert isinstance(context, dict)


def test_engine_answers_from_document(tmp_path):
    db = AssistantDB(":memory:")
    path = tmp_path / "policy.txt"
    path.write_text("Refunds are accepted within thirty days.", "utf-8")
    import_document(db, path)

    engine = AssistantEngine(db=db, router=MultiProviderRouter([OllamaProvider()]))
    captured = {}

    def fake_route(messages):
        captured["messages"] = messages
        return type(
            "R", (), {"content": "Thirty days.", "provider": "fake", "latency_ms": 1.0}
        )()

    engine.router.route_request = fake_route
    result = engine.process_query("what is the refund policy")

    assert result.response == "Thirty days."
    system_text = "\n".join(
        m["content"] for m in captured["messages"] if m["role"] == "system"
    )
    assert "thirty days" in system_text.lower()
    # History must be dropped when excerpts are present.
    assert all(m["role"] != "assistant" for m in captured["messages"])


def test_get_document_content_and_dedupe(tmp_path):
    db = AssistantDB(":memory:")
    doc_id = db.add_document(
        "/run/victoria/usb/guide.pdf",
        "guide.pdf",
        [
            (0, "Page one intro.", 1),
            (1, "Page one details.", 1),
            (2, "Page two summary.", 2),
        ],
    )
    assert db.has_document_path("/run/victoria/usb/guide.pdf")
    assert not db.has_document_path("/run/victoria/usb/other.pdf")

    content = db.get_document_content(doc_id)
    assert content is not None
    assert content["title"] == "guide.pdf"
    assert len(content["pages"]) == 2
    assert content["pages"][0]["page"] == 1
    assert "Page one intro." in content["pages"][0]["text"]
    assert "Page one details." in content["pages"][0]["text"]
    assert content["pages"][1]["page"] == 2
    assert content["pages"][1]["text"] == "Page two summary."
    assert db.get_document_content(9999) is None

    note_file = tmp_path / "notes.txt"
    note_file.write_text("Hello world.", "utf-8")
    assert import_directory(db, tmp_path) == ["notes.txt"]
    assert import_directory(db, tmp_path) == []


def test_hook_targets_named_document():
    db = AssistantDB(":memory:")
    db.add_document(
        "/run/victoria/usb/alpha.pdf",
        "alpha.pdf",
        [(0, "Alpha project budget is 1000.", 1)],
    )
    db.add_document(
        "/run/victoria/usb/beta.pdf",
        "beta.pdf",
        [(0, "Beta project budget is 2000.", 1)],
    )
    hook = DocumentHook(db=db)
    context = {}
    result = hook.execute("review beta.pdf", context)
    assert result.handled is False
    assert "Beta project" in context["documents"]
    assert "Alpha project" not in context["documents"]


def test_document_queries_bypass_question_cache():
    db = AssistantDB(":memory:")
    db.cache_answer("what is the budget?", "Old cached answer", source="fake")
    db.add_document(
        "/run/victoria/usb/budget.pdf",
        "budget.pdf",
        [(0, "The budget is 4200 dollars.", 1)],
    )
    engine = AssistantEngine(db=db)
    engine.router.route_request = lambda messages: type(
        "R",
        (),
        {
            "content": "The budget is 4200 dollars.",
            "provider": "fake",
            "latency_ms": 1.0,
        },
    )()

    res = engine.process_query("what is the budget?")
    assert res.source == "llm:fake"
    assert "4200" in res.response
    assert db.get_cached_answer("what is the budget?").answer == "Old cached answer"
