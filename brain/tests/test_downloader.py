#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import io
import tarfile
import tempfile
import unittest
from pathlib import Path

from daqiao_brain.downloader import download_binary


class TestDownloader(unittest.TestCase):
    def test_unknown_component_rejected(self):
        ok, msg = download_binary("unknown-bin")
        self.assertFalse(ok)
        self.assertIn("Unknown", msg)

    def test_download_soloist_from_local_tar_gz(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            archive = base / "soloist.tar.gz"
            dest = base / "bin"

            payload = b"#!/bin/sh\necho soloist\n"
            with tarfile.open(archive, "w:gz") as tar:
                info = tarfile.TarInfo("soloist")
                info.size = len(payload)
                tar.addfile(info, io.BytesIO(payload))

            progress_events = []
            ok, msg = download_binary(
                "soloist",
                dest_dir=dest,
                url_override=archive.as_uri(),
                on_progress=lambda pct, bps: progress_events.append((pct, bps)),
            )
            self.assertTrue(ok, msg)
            installed = dest / "soloist"
            self.assertTrue(installed.is_file())
            self.assertEqual(installed.read_bytes(), payload)
            self.assertTrue(progress_events)
            self.assertEqual(progress_events[-1][0], 100)
            self.assertGreater(progress_events[-1][1], 0)
