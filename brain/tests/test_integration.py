#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import os
import subprocess
import time
import unittest
from pathlib import Path

from victoria_brain.client import DaemonClient
from victoria_brain.db import AssistantDB
from victoria_brain.engine import AssistantEngine
from victoria_brain.hooks import HookRegistry, TimeHook
from victoria_brain.llm import MultiProviderRouter, OllamaProvider


class TestEndToEndIntegration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        repo_root = Path(__file__).resolve().parents[2]
        cls.daemon_bin = str(repo_root / "target" / "debug" / "victoria-daemon")

        cargo_bin = Path.home() / ".cargo" / "bin"
        env = os.environ.copy()
        env["PATH"] = f"{cargo_bin}{os.pathsep}{env.get('PATH', '')}"

        res = subprocess.run(
            ["cargo", "build", "--bin", "victoria-daemon"],
            cwd=str(repo_root),
            env=env,
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"Cargo build failed: {res.stderr}")

    def test_daemon_brain_handshake_and_query(self):
        port = 48199
        # Spawn daemon with low pulse interval so a trigger fires quickly
        proc = subprocess.Popen(
            [
                self.daemon_bin,
                "--port",
                str(port),
                "--threshold",
                "1000.0",
                "--pulse-interval",
                "5",
                "--silence-frames",
                "3",
                "--test-query",
                "what is the time",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )

        try:
            time.sleep(0.3)
            db = AssistantDB(":memory:")
            hooks = HookRegistry()
            hooks.register(TimeHook())
            router = MultiProviderRouter([OllamaProvider()])
            engine = AssistantEngine(db=db, router=router, hooks=hooks)

            client = DaemonClient(engine=engine, host="127.0.0.1", port=port)
            client.start(auto_reconnect=False)

            # Wait for client to connect and process the query from daemon
            time.sleep(1.0)
            client.stop()

            # Verify that query was processed and logged in conversation history
            history = db.get_recent_history("default", limit=50)
            user_msgs = [m for m in history if m["role"] == "user"]
            assistant_msgs = [m for m in history if m["role"] == "assistant"]

            self.assertTrue(len(user_msgs) >= 1)
            self.assertTrue(len(assistant_msgs) >= 1)
            self.assertEqual(user_msgs[0]["content"], "what is the time")
            self.assertIn("The current time is", assistant_msgs[0]["content"])
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                proc.kill()
            if proc.stdout:
                proc.stdout.close()
            if proc.stderr:
                proc.stderr.close()


if __name__ == "__main__":
    unittest.main()
