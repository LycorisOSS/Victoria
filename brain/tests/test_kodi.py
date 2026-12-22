#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest
from unittest.mock import patch

from victoria_brain.config import AppConfig
from victoria_brain.hooks.kodi import KodiHook, control_kodi


class TestKodi(unittest.TestCase):
    def test_default_disabled(self):
        cfg = AppConfig()
        self.assertFalse(cfg.kodi.enabled)
        cfg.apply_update({"kodi_enabled": True})
        self.assertTrue(cfg.kodi.enabled)

    def test_hook_matches_launch_and_exit(self):
        from unittest.mock import MagicMock

        spotify = MagicMock()
        hook = KodiHook(spotify_client=spotify)
        self.assertTrue(hook.can_handle("launch kodi"))
        self.assertTrue(hook.can_handle("exit kodi"))
        self.assertFalse(hook.can_handle("what time is it"))

        with patch(
            "victoria_brain.hooks.kodi.control_kodi",
            return_value=(True, "Launching Kodi."),
        ) as mock_ctrl:
            res = hook.execute("launch kodi", {})
            self.assertTrue(res.handled)
            self.assertEqual(res.response, "Launching Kodi.")
            spotify.pause.assert_called_once()
            mock_ctrl.assert_called_once_with("launch")

        with patch(
            "victoria_brain.hooks.kodi.control_kodi",
            return_value=(True, "Returning to Victoria."),
        ) as mock_ctrl:
            res = hook.execute("close kodi", {})
            self.assertTrue(res.handled)
            self.assertEqual(res.response, "Returning to Victoria.")
            mock_ctrl.assert_called_once_with("exit")

    def test_control_kodi_rejects_unknown_action(self):
        ok, msg = control_kodi("restart")
        self.assertFalse(ok)
        self.assertIn("Unknown", msg)
