#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SPLIT_SCRIPT = (
    Path(__file__).resolve().parents[2] / "scripts" / "split_release_image.sh"
)


class TestSplitReleaseImage(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.image = self.dir / "victoria.img.xz"
        self.payload = bytes(range(256)) * 4
        self.image.write_bytes(self.payload)

    def tearDown(self):
        self.tmp.cleanup()

    def _run(self, max_bytes):
        env = os.environ.copy()
        env["VICTORIA_SPLIT_PART_SIZE"] = "256"
        result = subprocess.run(
            ["bash", str(SPLIT_SCRIPT), str(self.image), str(max_bytes)],
            env=env,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return result

    def test_splits_oversized_image(self):
        self._run(512)

        parts = sorted(self.dir.glob("victoria.img.xz.[0-9][0-9][0-9]"))
        self.assertEqual(len(parts), 4)
        self.assertFalse(self.image.exists())
        self.assertEqual(b"".join(p.read_bytes() for p in parts), self.payload)

        readme = self.dir / "victoria.img.xz.README"
        self.assertIn("cat victoria.img.xz.", readme.read_text())
        self.assertIn("sha256sum -c victoria.img.xz.sha256", readme.read_text())

    def test_keeps_image_within_limit(self):
        self._run(4096)

        self.assertTrue(self.image.exists())
        self.assertEqual(list(self.dir.glob("*.001")), [])
        self.assertFalse((self.dir / "victoria.img.xz.README").exists())


if __name__ == "__main__":
    unittest.main()
