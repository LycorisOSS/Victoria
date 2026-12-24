#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import datetime
import unittest
from unittest.mock import MagicMock

from victoria_brain.client import DaemonClient
from victoria_brain.config import AppConfig
from victoria_brain.db import AssistantDB
from victoria_brain.engine import AssistantEngine
from victoria_brain.hooks import (
    MathUnitHook,
    QuickActionHook,
    TimeHook,
    WeatherHook,
)
from victoria_brain.protocol import IPCMessage


class TestCalendarAndTimeHook(unittest.TestCase):
    def setUp(self):
        self.hook = TimeHook()

    def test_relative_days_en_vi_ja(self):
        tomorrow = datetime.date.today() + datetime.timedelta(days=1)
        yesterday = datetime.date.today() - datetime.timedelta(days=1)

        self.assertTrue(self.hook.can_handle("what day is tomorrow"))
        res = self.hook.execute("what day is tomorrow", {"language": "en"})
        self.assertTrue(res.handled)
        self.assertIn(tomorrow.strftime("%A"), res.response)

        self.assertTrue(self.hook.can_handle("what day was yesterday"))
        res_y = self.hook.execute("what day was yesterday", {"language": "en"})
        self.assertTrue(res_y.handled)
        self.assertIn(yesterday.strftime("%A"), res_y.response)

        self.assertTrue(self.hook.can_handle("ngày mai là thứ mấy"))
        res_vi = self.hook.execute("ngày mai là thứ mấy", {"language": "vi"})
        self.assertTrue(res_vi.handled)
        self.assertIn("Ngày mai", res_vi.response)
        self.assertIn(str(tomorrow.day), res_vi.response)

        self.assertTrue(self.hook.can_handle("明日は何曜日"))
        res_ja = self.hook.execute("明日は何曜日", {"language": "ja"})
        self.assertTrue(res_ja.handled)
        self.assertIn("明日", res_ja.response)

    def test_offsets_leap_year_and_countdown(self):
        self.assertTrue(self.hook.can_handle("what day is in 5 days"))
        target = datetime.date.today() + datetime.timedelta(days=5)
        res = self.hook.execute("what day is in 5 days", {"language": "en"})
        self.assertIn(target.strftime("%A"), res.response)

        self.assertTrue(self.hook.can_handle("is 2028 a leap year"))
        res_leap = self.hook.execute("is 2028 a leap year", {"language": "en"})
        self.assertIn("Yes", res_leap.response)

        self.assertTrue(self.hook.can_handle("how many days in February 2028"))
        res_feb = self.hook.execute(
            "how many days in February 2028", {"language": "en"}
        )
        self.assertIn("29", res_feb.response)

        self.assertTrue(self.hook.can_handle("how many days until Christmas"))
        res_xmas = self.hook.execute(
            "how many days until Christmas", {"language": "en"}
        )
        self.assertIn("Christmas", res_xmas.response)

        # Leap day Feb 29 must not raise even in non-leap years.
        res_feb29 = self.hook.execute(
            "how many days until February 29", {"language": "en"}
        )
        self.assertTrue(res_feb29.handled)
        self.assertIn("February 29", res_feb29.response)

    def test_does_not_steal_weather_queries(self):
        self.assertFalse(self.hook.can_handle("will it rain tomorrow"))
        self.assertFalse(self.hook.can_handle("weather tomorrow"))
        self.assertFalse(self.hook.can_handle("ngày mai có mưa không"))


class TestWeatherHook(unittest.TestCase):
    def _fake_fetch(self, url: str):
        if "geocoding-api" in url:
            if "Orlando" in url:
                return {
                    "results": [
                        {
                            "latitude": 28.5383,
                            "longitude": -81.3792,
                            "name": "Orlando",
                            "admin1": "Florida",
                            "country": "United States",
                            "country_code": "US",
                            "population": 307573,
                        },
                        {
                            "latitude": -26.23,
                            "longitude": 27.91,
                            "name": "Orlando",
                            "admin1": "Gauteng",
                            "country": "South Africa",
                            "country_code": "ZA",
                            "population": 120000,
                        },
                    ]
                }
            if "Ho+Chi+Minh+City" in url:
                return {
                    "results": [
                        {
                            "latitude": 10.8231,
                            "longitude": 106.6297,
                            "name": "Ho Chi Minh City",
                            "country": "Vietnam",
                            "country_code": "VN",
                            "population": 8993082,
                        }
                    ]
                }
            return {
                "results": [
                    {
                        "latitude": 35.6762,
                        "longitude": 139.6503,
                        "name": "Tokyo",
                        "country": "Japan",
                        "country_code": "JP",
                        "population": 13960000,
                    }
                ]
            }
        return {
            "current": {
                "time": "2026-12-24T14:00",
                "temperature_2m": 26.4,
                "relative_humidity_2m": 72,
                "weather_code": 2,
                "wind_speed_10m": 10.0,
            },
            "hourly": {
                "time": [
                    "2026-12-24T14:00",
                    "2026-12-24T15:00",
                    "2026-12-24T16:00",
                    "2026-12-24T17:00",
                ],
                "temperature_2m": [26.4, 27.1, 26.0, 24.8],
                "weather_code": [2, 2, 61, 3],
                "precipitation_probability": [20, 30, 65, 25],
            },
            "daily": {
                "weather_code": [2, 61, 0],
                "temperature_2m_max": [30.0, 27.0, 29.0],
                "temperature_2m_min": [22.0, 21.0, 20.0],
                "precipitation_probability_max": [20, 75, 10],
            },
        }

    def test_current_and_tomorrow_weather(self):
        hook = WeatherHook(fetch_json=self._fake_fetch)
        self.assertTrue(hook.can_handle("what's the weather today"))
        res = hook.execute("what's the weather today", {"language": "en"})
        self.assertTrue(res.handled)
        self.assertIn("26°C", res.response)
        self.assertIn("partly cloudy", res.response)
        self.assertEqual(len(res.data["card"]["hourly"]), 4)
        self.assertEqual(res.data["card"]["hourly"][0]["time"], "Now")
        self.assertEqual(res.data["card"]["hourly"][1]["time"], "15:00")

        self.assertTrue(hook.can_handle("will it rain tomorrow"))
        res_rain = hook.execute("will it rain tomorrow", {"language": "en"})
        self.assertIn("75%", res_rain.response)
        self.assertIn("umbrella", res_rain.response)

        res_city = hook.execute("weather in Tokyo", {"language": "en"})
        self.assertIn("Tokyo", res_city.response)

        res_hcm = hook.execute("weather in HCM", {"language": "en"})
        self.assertIn("Ho Chi Minh City", res_hcm.response)
        self.assertIn("Ho Chi Minh City", res_hcm.data["card"]["location"])

        # Contextual follow-up remembers Ho Chi Minh City instead of resetting.
        self.assertTrue(hook.can_handle("what about tomorrow"))
        res_fu = hook.execute("what about tomorrow", {"language": "en"})
        self.assertIn("Ho Chi Minh City", res_fu.response)
        self.assertIn("Tomorrow", res_fu.response)

        # Follow-up switching to another city works too.
        self.assertTrue(hook.can_handle("what about Tokyo"))
        res_fu_tokyo = hook.execute("what about Tokyo", {"language": "en"})
        self.assertIn("Tokyo", res_fu_tokyo.response)

    def test_llm_disambiguates_city_and_state(self):
        fake_router = MagicMock()
        fake_router.generate.return_value = MagicMock(
            content="Orlando, Florida, United States"
        )
        hook = WeatherHook(
            fetch_json=self._fake_fetch,
            router_getter=lambda: fake_router,
        )
        res = hook.execute("weather in Orlando, FL", {"language": "en"})
        self.assertTrue(res.handled)
        fake_router.generate.assert_called_once()
        self.assertIn("Orlando, United States", res.response)
        self.assertEqual(res.data["card"]["location"], "Orlando, United States")

        # City-before-weather form and unknown city handling.
        res_prefix = hook.execute("Orlando, FL weather", {"language": "en"})
        self.assertIn("Orlando, United States", res_prefix.response)

        def _empty_geo(url: str):
            if "geocoding-api" in url:
                return {"results": []}
            return self._fake_fetch(url)

        hook_empty = WeatherHook(fetch_json=_empty_geo)
        res_unknown = hook_empty.execute("weather in Atlantis9999", {"language": "en"})
        self.assertTrue(res_unknown.handled)
        self.assertIn("couldn't find weather", res_unknown.response.lower())

        res_vi = hook.execute("ngày mai có mưa không", {"language": "vi"})
        self.assertIn("75%", res_vi.response)
        self.assertIn("mang theo ô", res_vi.response)

    def test_ignores_smart_home_thermostat_commands(self):
        hook = WeatherHook(fetch_json=self._fake_fetch)
        self.assertFalse(hook.can_handle("set air conditioner temperature to 24"))
        self.assertFalse(hook.can_handle("chỉnh nhiệt độ điều hòa 25 độ"))

    def test_handles_network_failure_gracefully(self):
        def _boom(_url: str):
            raise OSError("offline")

        hook = WeatherHook(fetch_json=_boom)
        res = hook.execute("what's the weather", {"language": "en"})
        self.assertTrue(res.handled)
        self.assertIn("network", res.response.lower())


class TestUtilityHooks(unittest.TestCase):
    def test_math_and_units(self):
        hook = MathUnitHook()
        self.assertTrue(hook.can_handle("what is 24 times 17"))
        res = hook.execute("what is 24 times 17", {"language": "en"})
        self.assertIn("408", res.response)

        res_pct = hook.execute("15% of 200", {"language": "en"})
        self.assertIn("30", res_pct.response)

        res_sqrt = hook.execute("square root of 144", {"language": "en"})
        self.assertIn("12", res_sqrt.response)

        res_temp = hook.execute("100 fahrenheit to celsius", {"language": "en"})
        self.assertIn("37.78", res_temp.response)

        res_km = hook.execute("10 km to miles", {"language": "en"})
        self.assertIn("6.21", res_km.response)

        res_div0 = hook.execute("what is 10 / 0", {"language": "en"})
        self.assertTrue(res_div0.handled)
        self.assertIn("divide by zero", res_div0.response.lower())

    def test_quick_actions_and_dismissal(self):
        hook = QuickActionHook()
        res_coin = hook.execute("flip a coin", {"language": "en"})
        self.assertTrue(res_coin.handled)
        self.assertIn(res_coin.data["coin"], ("heads", "tails"))

        res_dice = hook.execute("roll 2 dice", {"language": "en"})
        self.assertEqual(len(res_dice.data["rolls"]), 2)

        res_rand = hook.execute(
            "pick a random number between 5 and 10", {"language": "en"}
        )
        self.assertGreaterEqual(res_rand.data["number"], 5)
        self.assertLessEqual(res_rand.data["number"], 10)

        res_bye = hook.execute("thanks victoria", {"language": "en"})
        self.assertTrue(res_bye.handled)
        self.assertTrue(res_bye.data.get("end_conversation"))


class TestContinuousVoiceHandling(unittest.TestCase):
    def setUp(self):
        self.db = AssistantDB(":memory:")
        self.cfg = AppConfig()
        self.engine = AssistantEngine(db=self.db)
        self.client = DaemonClient(engine=self.engine, config=self.cfg)
        self.client._send_message = MagicMock()

    def tearDown(self):
        if self.client._followup_timer is not None:
            self.client._followup_timer.cancel()

    def test_followup_opens_wake_gate_when_wake_listener_active(self):
        self.client._wake_listener = MagicMock()
        self.client._continue_conversation = True
        self.client._handle_message(IPCMessage("playback_done", {}))

        sent_types = [
            call.args[0].msg_type for call in self.client._send_message.call_args_list
        ]
        self.assertIn("wake_detected", sent_types)
        self.assertIn("trigger_detected", sent_types)
        self.assertTrue(self.client._wake_pending)

    def test_three_chunk_continuous_utterance_does_not_cut_off_at_chunk_two(self):
        self.client.stt_engine = MagicMock()
        self.client.stt_engine.transcribe_bytes.side_effect = [
            "part one",
            "part two",
            "part three",
        ]
        self.client._handle_voice_query = MagicMock()
        self.client._wake_pending = True

        self.client._process_audio_utterance(b"\x01\x00", continuation=True)
        self.client._process_audio_utterance(b"\x01\x00", continuation=True)
        self.client._handle_voice_query.assert_not_called()

        self.client._process_audio_utterance(b"\x01\x00", continuation=False)
        self.client._handle_voice_query.assert_called_once_with(
            "part one part two part three", wake_triggered=True
        )


if __name__ == "__main__":
    unittest.main()
