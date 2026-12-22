#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest

from victoria_brain.i18n import I18nManager, detect_language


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

    def test_default_language_configuration(self):
        # Default is Vietnamese
        self.i18n.default_language = "vi"
        self.assertEqual(self.i18n.default_language, "vi")
        self.assertIn("chưa được cấu hình", self.i18n.t("smarthome.not_configured"))

        # Switch to English
        self.i18n.default_language = "en"
        self.assertEqual(self.i18n.default_language, "en")
        self.assertIn(
            "Smart home is not configured", self.i18n.t("smarthome.not_configured")
        )

        # Switch to Japanese
        self.i18n.default_language = "ja"
        self.assertEqual(self.i18n.default_language, "ja")
        self.assertIn(
            "スマートホームが設定されていません",
            self.i18n.t("smarthome.not_configured"),
        )

    def test_regional_language_codes_use_base_locale(self):
        self.i18n.default_language = "vi-VN"
        self.assertEqual(self.i18n.default_language, "vi")
        self.assertIn("chưa được cấu hình", self.i18n.t("smarthome.not_configured"))
        self.assertEqual(self.i18n.t("timers.fired", lang="vi-VN"), "Đã hết giờ!")

    def test_config_i18n_parsing(self):
        from victoria_brain.config import AppConfig

        # Test default
        cfg = AppConfig.from_dict({})
        self.assertEqual(cfg.i18n.default_language, "vi")

        # Test explicit i18n section
        cfg_en = AppConfig.from_dict({"i18n": {"default_language": "en"}})
        self.assertEqual(cfg_en.i18n.default_language, "en")
        self.assertEqual(cfg_en.speech.language, "en")

        # Test speech fallback
        cfg_ja = AppConfig.from_dict({"speech": {"language": "ja"}})
        self.assertEqual(cfg_ja.i18n.default_language, "ja")

    def test_gui_strings_present(self):
        for lang in ["en", "vi", "ja"]:
            self.assertTrue(
                self.i18n.t("gui.smarthome_unconfigured_title", lang=lang)
                != "gui.smarthome_unconfigured_title"
            )
            self.assertTrue(
                self.i18n.t("gui.spotify_unconfigured_title", lang=lang)
                != "gui.spotify_unconfigured_title"
            )

    def test_detect_language_uses_word_boundaries(self):
        from victoria_brain.i18n.manager import detect_language

        self.assertEqual(
            detect_language("Good morning, check battery status in the garden"),
            "en",
        )
        self.assertEqual(detect_language("bat den phong khach"), "vi")


if __name__ == "__main__":
    unittest.main()
