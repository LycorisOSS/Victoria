#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import tempfile
from pathlib import Path
import unittest

from daqiao_brain.i18n import I18nManager, detect_language


class TestI18n(unittest.TestCase):
    def setUp(self):
        self.i18n = I18nManager()

    def test_builtin_locales_loaded(self):
        langs = self.i18n.get_available_languages()
        self.assertIn("en", langs)
        self.assertIn("vi", langs)
        self.assertIn("ja", langs)

    def test_translations_english(self):
        res = self.i18n.t("smarthome.turned_on", lang="en", name="Kitchen Light")
        self.assertEqual(res, "Turned on Kitchen Light.")

        res_unconf = self.i18n.t("spotify.not_configured", lang="en")
        self.assertIn("Spotify is not configured", res_unconf)

    def test_translations_vietnamese(self):
        res = self.i18n.t("smarthome.turned_on", lang="vi", name="Đèn bếp")
        self.assertEqual(res, "Đã bật Đèn bếp.")

        res_unconf = self.i18n.t("smarthome.not_configured", lang="vi")
        self.assertIn("chưa được cấu hình", res_unconf)

    def test_translations_japanese(self):
        res = self.i18n.t("smarthome.turned_on", lang="ja", name="キッチンの照明")
        self.assertEqual(res, "キッチンの照明をオンにしました。")

    def test_fallback_behavior(self):
        # Unsupported language falls back to English
        res = self.i18n.t("smarthome.turned_on", lang="es", name="Lamp")
        self.assertEqual(res, "Turned on Lamp.")

        # Completely unknown key returns the key itself
        self.assertEqual(self.i18n.t("unknown.key.name", lang="vi"), "unknown.key.name")

    def test_language_detection(self):
        self.assertEqual(detect_language("Bật đèn phòng khách"), "vi")
        self.assertEqual(detect_language("tat den phong ngu"), "vi")
        self.assertEqual(detect_language("部屋の電気をつけて"), "ja")
        self.assertEqual(detect_language("Turn on the living room light"), "en")

    def test_custom_locales_directory(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            es_file = Path(tmp_dir) / "es.json"
            es_file.write_text(
                '{"greeting": {"welcome": "Hola, soy Daqiao."}}', encoding="utf-8"
            )

            custom_i18n = I18nManager(custom_locales_dir=tmp_dir)
            self.assertIn("es", custom_i18n.get_available_languages())
            self.assertEqual(
                custom_i18n.t("greeting.welcome", lang="es"), "Hola, soy Daqiao."
            )


if __name__ == "__main__":
    unittest.main()
