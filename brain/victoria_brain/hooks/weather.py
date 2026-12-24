#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Local weather hook backed by Open-Meteo (no API key required)."""

from __future__ import annotations

import datetime
import json
import logging
import re
import time
import urllib.parse
import urllib.request
from typing import Any, Callable, Optional

from ..db import normalize_query
from ..i18n import detect_language
from .base import BaseHook, HookResult

logger = logging.getLogger(__name__)

_FOLLOWUP_WEATHER_RE = re.compile(
    r"^(?:what about|how about|and|con)\s+(.+?)(?:\s+thi sao)?$",
    re.IGNORECASE,
)
_WEATHER_PATTERNS = [
    re.compile(p, re.IGNORECASE)
    for p in (
        r"\b(weather|forecast)\b",
        r"\b(temperature|how hot|how cold|how warm)\b",
        r"\b(will it rain|is it raining|going to rain|chance of rain|need an umbrella)\b",
        r"\b(thoi tiet|du bao thoi tiet|nhiet do|bao nhieu do|troi the nao)\b",
        r"\b(co mua khong|troi co mua|can mang o|can ao mua)\b",
        r"天気|気温|雨が降|傘が必要|予報",
    )
]

_SMART_HOME_TEMP_EXCLUDE = re.compile(
    r"\b(set|change|turn|ac|air conditioner|thermostat|heater|dieu hoa|may lanh|dat nhiet do|chinh nhiet do)\b",
    re.IGNORECASE,
)

_CITY_EN_RE = re.compile(
    r"\b(?:in|for|at)\s+([A-Za-z][A-Za-z0-9\s,\.\-]{1,48}?)"
    r"(?:\s+(?:today|tomorrow|now|right now|tonight|this week|this weekend|next week|on\s+\w+))?$",
    re.IGNORECASE,
)
_CITY_BEFORE_WEATHER_RE = re.compile(
    r"^(?:what(?:'s| is)\s+(?:the\s+)?)?([A-Za-z][A-Za-z0-9\s,\.\-]{1,36}?)\s+"
    r"(?:weather|forecast|temperature)\b",
    re.IGNORECASE,
)
_CITY_VI_RE = re.compile(
    r"\b(?:o|tai|thoi tiet|du bao thoi tiet)\s+([A-Za-z][A-Za-z0-9\s,\.\-]{1,48}?)"
    r"(?:\s+(?:hom nay|ngay mai|ngay kia|bay gio|hien tai|tuan nay|tuan sau|co mua khong|the nao))?$",
    re.IGNORECASE,
)

_CITY_ALIASES: dict[str, str] = {
    "hcm": "Ho Chi Minh City",
    "hcmc": "Ho Chi Minh City",
    "tphcm": "Ho Chi Minh City",
    "tp hcm": "Ho Chi Minh City",
    "sai gon": "Ho Chi Minh City",
    "saigon": "Ho Chi Minh City",
    "ho chi minh": "Ho Chi Minh City",
    "hn": "Hanoi",
    "ha noi": "Hanoi",
    "dn": "Da Nang",
    "da nang": "Da Nang",
    "hp": "Haiphong",
    "hai phong": "Haiphong",
    "ct": "Can Tho",
    "can tho": "Can Tho",
    "nyc": "New York",
    "la": "Los Angeles",
    "sf": "San Francisco",
    "dc": "Washington",
    "kl": "Kuala Lumpur",
    "hk": "Hong Kong",
    "bkk": "Bangkok",
    "sg": "Singapore",
}

_WMO_CODES: dict[int, tuple[str, str, str]] = {
    0: ("clear skies", "trời quang", "快晴"),
    1: ("mostly clear", "ít mây", "晴れ"),
    2: ("partly cloudy", "có mây rải rác", "一部曇り"),
    3: ("overcast", "nhiều mây", "曇り"),
    45: ("foggy", "có sương mù", "霧"),
    48: ("icy fog", "sương mù dày", "着氷性の霧"),
    51: ("light drizzle", "mưa phùn nhẹ", "弱い霧雨"),
    53: ("drizzle", "mưa phùn", "霧雨"),
    55: ("heavy drizzle", "mưa phùn dày", "強い霧雨"),
    61: ("light rain", "mưa nhẹ", "小雨"),
    63: ("rain", "có mưa", "雨"),
    65: ("heavy rain", "mưa to", "大雨"),
    71: ("light snow", "tuyết nhẹ", "小雪"),
    73: ("snow", "có tuyết", "雪"),
    75: ("heavy snow", "tuyết dày", "大雪"),
    80: ("rain showers", "mưa rào nhẹ", "にわか雨"),
    81: ("moderate showers", "mưa rào", "にわか雨"),
    82: ("heavy showers", "mưa rào lớn", "激しいにわか雨"),
    95: ("thunderstorms", "có dông", "雷雨"),
    96: ("thunderstorms with hail", "mưa dông kèm mưa đá", "ひょうを伴う雷雨"),
    99: ("severe thunderstorms", "dông mạnh kèm mưa đá", "激しい雷雨"),
}


def _describe_wmo(code: int, lang: str) -> str:
    en, vi, ja = _WMO_CODES.get(code, ("mixed conditions", "nhiều mây", "曇り"))
    if lang == "vi":
        return vi
    if lang == "ja":
        return ja
    return en


def _default_fetch_json(url: str, timeout: float = 5.0) -> dict[str, Any]:
    req = urllib.request.Request(url, headers={"User-Agent": "Victoria-Assistant/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


class WeatherHook(BaseHook):
    """Handles current weather, forecast, and rain queries via Open-Meteo."""

    def __init__(
        self,
        latitude: float = 21.0285,
        longitude: float = 105.8542,
        units: str = "metric",
        fetch_json: Optional[Callable[[str], dict[str, Any]]] = None,
        router_getter: Optional[Callable[[], Any]] = None,
        cache_ttl_seconds: float = 300.0,
    ) -> None:
        self.latitude = latitude
        self.longitude = longitude
        self.units = units
        self._fetch_json = fetch_json or _default_fetch_json
        self._router_getter = router_getter
        self._cache_ttl = cache_ttl_seconds
        self._cache: dict[str, tuple[float, dict[str, Any]]] = {}
        self._last_place: Optional[tuple[float, float, str, float]] = None
        self._last_weather_at: float = 0.0

    @property
    def name(self) -> str:
        return "weather"

    def can_handle(self, query: str) -> bool:
        folded = normalize_query(query, strip_diacritics=True)
        if _SMART_HOME_TEMP_EXCLUDE.search(folded):
            return False
        if any(p.search(query) or p.search(folded) for p in _WEATHER_PATTERNS):
            return True
        # Handle short contextual follow-ups right after a weather query
        # (e.g. "what about tomorrow", "how about Tokyo", "còn ngày mai thì sao").
        if (
            self._last_weather_at > 0.0
            and (time.monotonic() - self._last_weather_at) <= 180.0
            and _FOLLOWUP_WEATHER_RE.match(folded)
        ):
            return True
        return False

    def _detect_lang(self, query: str, folded: str, context: dict[str, Any]) -> str:
        if any(
            k in folded
            for k in (
                "thoi tiet",
                "nhiet do",
                "bao nhieu do",
                "troi the nao",
                "co mua",
                "ngay mai",
                "hom nay",
            )
        ):
            return "vi"
        if any(ch in query for ch in ("天", "気", "雨", "傘", "予")):
            return "ja"
        lang = context.get("language") if context else None
        if lang:
            return str(lang).split("-")[0].lower()
        return detect_language(query)

    def _extract_city(self, query: str, folded: str) -> Optional[str]:
        non_places = {
            "outside",
            "here",
            "my area",
            "the",
            "today",
            "tomorrow",
            "tonight",
            "now",
            "current",
            "local",
            "ngoai troi",
            "day",
            "hom nay",
            "ngay mai",
            "ngay kia",
            "hien tai",
            "bay gio",
            "the nao",
            "ra sao",
            "o day",
            "co mua khong",
        }
        for pattern, src in (
            (_CITY_EN_RE, query.strip(" ?!")),
            (_CITY_EN_RE, folded),
            (_CITY_BEFORE_WEATHER_RE, query.strip(" ?!")),
            (_CITY_VI_RE, folded),
        ):
            m = pattern.search(src)
            if not m:
                continue
            city = m.group(1).strip(" .,?!")
            # Strip leading filler words like "o " or "tai "
            city = re.sub(r"^(?:o|tai|in|at|for)\s+", "", city, flags=re.IGNORECASE)
            if city.lower() in non_places:
                continue
            if len(city) >= 2:
                return city
        return None

    def _resolve_location_with_llm(self, query: str) -> Optional[tuple[str, str, str]]:
        """Ask the configured LLM to normalize an unclear or abbreviated location."""
        if not self._router_getter:
            return None
        router = self._router_getter()
        if router is None:
            return None
        messages = [
            {
                "role": "system",
                "content": (
                    "Extract and normalize the place name from a weather query. "
                    'Reply ONLY with "City, Region, Country" or "City, Country" '
                    'in English (for example: "Ho Chi Minh City, Vietnam" or '
                    '"Orlando, Florida, United States"). If no place is mentioned, '
                    'reply ONLY "NONE".'
                ),
            },
            {"role": "user", "content": query},
        ]
        try:
            resp = router.generate(messages, temperature=0.0)
            raw = (getattr(resp, "content", "") or "").strip().splitlines()[0].strip()
            raw = re.sub(
                r"^(?:the\s+)?(?:city|location|place|answer)\s*(?:is|:)\s*",
                "",
                raw,
                flags=re.IGNORECASE,
            )
            raw = raw.strip(" \"'.,")
            if not raw or raw.upper() == "NONE" or len(raw) > 100:
                return None
            parts = [p.strip() for p in raw.split(",") if p.strip()]
            if not parts:
                return None
            city = parts[0]
            region = parts[1] if len(parts) >= 3 else ""
            country = parts[-1] if len(parts) >= 2 else ""
            return city, region, country
        except Exception as exc:
            logger.debug("LLM location resolution skipped: %s", exc)
            return None

    @staticmethod
    def _name_matches_query(query_city: str, result_name: str) -> bool:
        q = normalize_query(query_city, strip_diacritics=True)
        r = normalize_query(result_name, strip_diacritics=True)
        if not q or not r:
            return False
        if q in r or r in q:
            return True
        return bool(set(q.split()) & set(r.split()))

    def _search_open_meteo_geo(
        self, city: str, region: str = "", country: str = ""
    ) -> Optional[tuple[float, float, str]]:
        url = (
            "https://geocoding-api.open-meteo.com/v1/search?"
            + urllib.parse.urlencode({"name": city, "count": 10, "format": "json"})
        )
        data = self._fetch_json(url)
        results = data.get("results") or []
        if not results:
            return None

        reg_l = region.lower().strip()
        ctry_l = country.lower().strip()

        def _score(item: dict[str, Any]) -> tuple[int, int, int]:
            c_name = str(item.get("country") or "").lower()
            c_code = str(item.get("country_code") or "").lower()
            admin1 = str(item.get("admin1") or "").lower()
            ctry_match = (
                1
                if ctry_l and (ctry_l in c_name or c_name in ctry_l or ctry_l == c_code)
                else 0
            )
            reg_match = 1 if reg_l and (reg_l in admin1 or admin1 in reg_l) else 0
            pop = int(item.get("population") or 0)
            return (ctry_match, reg_match, pop)

        best = max(results, key=_score)
        if (
            not reg_l
            and not ctry_l
            and not self._name_matches_query(city, str(best.get("name") or ""))
        ):
            return None
        lat = float(best["latitude"])
        lon = float(best["longitude"])
        name = str(best.get("name") or city)
        country_lbl = str(best.get("country") or country).strip()
        label = f"{name}, {country_lbl}" if country_lbl else name
        return lat, lon, label

    def _geocode(
        self, raw_city: str, full_query: str = ""
    ) -> Optional[tuple[float, float, str]]:
        cache_key = f"geo:{raw_city.lower().strip()}"
        now = time.monotonic()
        cached = self._cache.get(cache_key)
        if cached and now - cached[0] < 3600.0:
            res = cached[1]
            return res["lat"], res["lon"], res["name"]

        parts = [p.strip() for p in raw_city.split(",") if p.strip()]
        base_city = parts[0] if parts else raw_city.strip()
        qualifier = parts[1] if len(parts) >= 2 else ""

        looks_unclear = (
            len(base_city) <= 4
            or (qualifier and len(qualifier) <= 3)
            or len(parts) >= 2
        )

        resolved: Optional[tuple[float, float, str]] = None
        if not looks_unclear:
            resolved = self._search_open_meteo_geo(base_city)

        if resolved is None and full_query:
            llm_loc = self._resolve_location_with_llm(full_query)
            if llm_loc is not None:
                llm_city, llm_region, llm_country = llm_loc
                resolved = self._search_open_meteo_geo(
                    llm_city, region=llm_region, country=llm_country
                )

        if resolved is None:
            canonical = _CITY_ALIASES.get(
                raw_city.lower().strip(),
                _CITY_ALIASES.get(base_city.lower().strip(), base_city),
            )
            resolved = self._search_open_meteo_geo(
                canonical, region=qualifier, country=qualifier
            )

        if resolved is not None:
            lat, lon, label = resolved
            self._cache[cache_key] = (now, {"lat": lat, "lon": lon, "name": label})
            return lat, lon, label
        return None

    def _fetch_forecast(self, lat: float, lon: float) -> dict[str, Any]:
        is_imperial = str(self.units).lower() == "imperial"
        temp_unit = "fahrenheit" if is_imperial else "celsius"
        wind_unit = "mph" if is_imperial else "kmh"
        key = f"wx:{lat:.3f}:{lon:.3f}:{temp_unit}"
        now = time.monotonic()
        cached = self._cache.get(key)
        if cached and now - cached[0] < self._cache_ttl:
            return cached[1]

        params = urllib.parse.urlencode(
            {
                "latitude": f"{lat:.4f}",
                "longitude": f"{lon:.4f}",
                "current": "temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m",
                "hourly": "temperature_2m,weather_code,precipitation_probability",
                "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
                "temperature_unit": temp_unit,
                "wind_speed_unit": wind_unit,
                "timezone": "auto",
                "forecast_days": 5,
            }
        )
        data = self._fetch_json(f"https://api.open-meteo.com/v1/forecast?{params}")
        self._cache[key] = (now, data)
        return data

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        folded = normalize_query(query, strip_diacritics=True)
        lang = self._detect_lang(query, folded, context)
        unit_sym = "°F" if str(self.units).lower() == "imperial" else "°C"

        day_offset = 0
        if "day after tomorrow" in folded or "ngay kia" in folded or "明後日" in query:
            day_offset = 2
        elif "tomorrow" in folded or "ngay mai" in folded or "明日" in query:
            day_offset = 1

        asks_rain = any(
            k in folded for k in ("rain", "umbrella", "mua", "mang o", "ao mua")
        ) or ("雨" in query or "傘" in query)

        lat, lon = self.latitude, self.longitude
        place_label = ""
        city = self._extract_city(query, folded)
        if not city and _FOLLOWUP_WEATHER_RE.match(folded):
            m_fu = _FOLLOWUP_WEATHER_RE.match(
                query.strip(" ?!")
            ) or _FOLLOWUP_WEATHER_RE.match(folded)
            if m_fu:
                candidate = m_fu.group(1).strip(" .,?!")
                cand_folded = normalize_query(candidate, strip_diacritics=True)
                if cand_folded not in {
                    "today",
                    "tomorrow",
                    "day after tomorrow",
                    "tonight",
                    "this weekend",
                    "hom nay",
                    "ngay mai",
                    "ngay kia",
                    "toi nay",
                } and not cand_folded.startswith(("hom ", "ngay ", "toi ")):
                    city = re.sub(
                        r"^(?:in|at|for|o|tai)\s+", "", candidate, flags=re.IGNORECASE
                    )
        try:
            if city:
                geo = self._geocode(city, full_query=query)
                if not geo:
                    msg = {
                        "vi": f"Tôi không tìm thấy thời tiết cho '{city}'.",
                        "ja": f"「{city}」の天気が見つかりませんでした。",
                    }.get(lang, f"I couldn't find weather for '{city}'.")
                    return HookResult(handled=True, response=msg)
                lat, lon, place_label = geo
                self._last_place = (lat, lon, place_label, time.monotonic())
            elif (
                self._last_place is not None
                and (time.monotonic() - self._last_place[3]) <= 180.0
            ):
                lat, lon, place_label, _ = self._last_place
            data = self._fetch_forecast(lat, lon)
            self._last_weather_at = time.monotonic()
        except Exception as exc:
            logger.warning("Weather lookup failed: %s", exc)
            msg = {
                "vi": "Tôi không thể lấy thông tin thời tiết lúc này. Hãy kiểm tra kết nối mạng.",
                "ja": "現在天気情報を取得できません。ネットワーク接続を確認してください。",
            }.get(
                lang,
                "I couldn't fetch the weather right now. Please check your network connection.",
            )
            return HookResult(handled=True, response=msg)

        daily = data.get("daily") or {}
        hourly = data.get("hourly") or {}
        current = data.get("current") or {}

        cur_temp = round(float(current.get("temperature_2m", 0) or 0))
        cur_humidity = int(current.get("relative_humidity_2m", 0) or 0)
        cur_wind = round(float(current.get("wind_speed_10m", 0) or 0))
        cur_code = int(current.get("weather_code", 0) or 0)
        wind_unit = "mph" if str(self.units).lower() == "imperial" else "km/h"

        # Build next 8 upcoming hourly slots for timely/hourly visualization.
        h_times = hourly.get("time") or []
        h_temps = hourly.get("temperature_2m") or []
        h_codes = hourly.get("weather_code") or []
        h_rains = hourly.get("precipitation_probability") or []
        cur_time_str = str(current.get("time") or "")
        start_h_idx = 0
        if cur_time_str and h_times:
            cur_prefix = cur_time_str[:13]  # "YYYY-MM-DDTHH"
            for idx_h, ts in enumerate(h_times):
                if str(ts)[:13] >= cur_prefix:
                    start_h_idx = idx_h
                    break
        now_lbl = {"vi": "Bây giờ", "ja": "現在"}.get(lang, "Now")
        hourly_slots: list[dict[str, Any]] = []
        for offset, idx_h in enumerate(
            range(start_h_idx, min(len(h_times), start_h_idx + 8))
        ):
            ts_str = str(h_times[idx_h])
            hhmm = ts_str[11:16] if len(ts_str) >= 16 else ts_str
            slot_code = int(h_codes[idx_h] if idx_h < len(h_codes) else cur_code)
            hourly_slots.append(
                {
                    "time": now_lbl if offset == 0 else hhmm,
                    "temp": round(
                        float(h_temps[idx_h] if idx_h < len(h_temps) else cur_temp)
                    ),
                    "weather_code": slot_code,
                    "rain_prob": int(
                        (h_rains[idx_h] if idx_h < len(h_rains) else 0) or 0
                    ),
                }
            )

        dates = daily.get("time") or []
        highs = daily.get("temperature_2m_max") or []
        lows = daily.get("temperature_2m_min") or []
        codes = daily.get("weather_code") or []
        rains = daily.get("precipitation_probability_max") or []
        n_days = min(5, max(len(highs), len(lows), len(codes)))
        short_wd = {
            "vi": ["T2", "T3", "T4", "T5", "T6", "T7", "CN"],
            "ja": ["月", "火", "水", "木", "金", "土", "日"],
            "en": ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"],
        }.get(lang, ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
        today_lbl = {"vi": "Hôm nay", "ja": "今日"}.get(lang, "Today")
        today_date = datetime.date.today()

        forecast_days: list[dict[str, Any]] = []
        for i in range(n_days):
            d_str = (
                str(dates[i])
                if i < len(dates)
                else (today_date + datetime.timedelta(days=i)).isoformat()
            )
            if i == 0:
                lbl = today_lbl
            else:
                try:
                    wd = datetime.date.fromisoformat(d_str).weekday()
                except ValueError:
                    wd = (today_date + datetime.timedelta(days=i)).weekday()
                lbl = short_wd[wd]
            d_code = int(codes[i] if i < len(codes) else cur_code)
            forecast_days.append(
                {
                    "date": d_str,
                    "label": lbl,
                    "high": round(float(highs[i] if i < len(highs) else cur_temp)),
                    "low": round(float(lows[i] if i < len(lows) else cur_temp)),
                    "weather_code": d_code,
                    "condition": _describe_wmo(d_code, lang),
                    "rain_prob": int((rains[i] if i < len(rains) else 0) or 0),
                }
            )

        weather_card: dict[str, Any] = {
            "type": "weather",
            "location": place_label
            or ({"vi": "Vị trí hiện tại", "ja": "現在地"}.get(lang, "Local Weather")),
            "unit": unit_sym,
            "highlight_day": day_offset,
            "current": {
                "temp": cur_temp,
                "humidity": cur_humidity,
                "wind": cur_wind,
                "wind_unit": wind_unit,
                "weather_code": cur_code,
                "condition": _describe_wmo(cur_code, lang),
            },
            "hourly": hourly_slots,
            "days": forecast_days,
        }

        if day_offset > 0 or asks_rain:
            idx = min(day_offset, max(0, len(daily.get("temperature_2m_max", [])) - 1))
            hi = round(float((daily.get("temperature_2m_max") or [0])[idx]))
            lo = round(float((daily.get("temperature_2m_min") or [0])[idx]))
            code = int((daily.get("weather_code") or [0])[idx])
            rain_prob = int(
                (daily.get("precipitation_probability_max") or [0])[idx] or 0
            )
            cond = _describe_wmo(code, lang)

            if lang == "vi":
                when = {0: "Hôm nay", 1: "Ngày mai", 2: "Ngày kia"}[day_offset]
                where = f" ở {place_label}" if place_label else ""
                if asks_rain:
                    advice = (
                        "Bạn nên mang theo ô."
                        if rain_prob >= 40
                        else "Khả năng mưa thấp."
                    )
                    resp = (
                        f"{when}{where} {cond}, xác suất mưa {rain_prob}%, "
                        f"nhiệt độ từ {lo}{unit_sym} đến {hi}{unit_sym}. {advice}"
                    )
                else:
                    resp = (
                        f"{when}{where} {cond}, nhiệt độ từ {lo}{unit_sym} đến "
                        f"{hi}{unit_sym}, xác suất mưa {rain_prob}%."
                    )
            elif lang == "ja":
                when = {0: "今日", 1: "明日", 2: "明後日"}[day_offset]
                where = f"{place_label}の" if place_label else ""
                resp = (
                    f"{when}の{where}天気は{cond}、最高{hi}{unit_sym}・最低{lo}{unit_sym}、"
                    f"降水確率は{rain_prob}%です。"
                )
            else:
                when = {
                    0: "Today",
                    1: "Tomorrow",
                    2: "The day after tomorrow",
                }[day_offset]
                where = f" in {place_label}" if place_label else ""
                if asks_rain:
                    advice = (
                        "You might want an umbrella."
                        if rain_prob >= 40
                        else "Rain looks unlikely."
                    )
                    resp = (
                        f"{when}{where}: {cond} with a {rain_prob}% chance of rain, "
                        f"high of {hi}{unit_sym} and low of {lo}{unit_sym}. {advice}"
                    )
                else:
                    resp = (
                        f"{when}{where} will be {cond}, with a high of {hi}{unit_sym}, "
                        f"low of {lo}{unit_sym}, and a {rain_prob}% chance of rain."
                    )
            return HookResult(
                handled=True,
                response=resp,
                data={
                    "hook_name": "weather",
                    "high": hi,
                    "low": lo,
                    "rain_probability": rain_prob,
                    "card": weather_card,
                },
            )

        temp = round(float(current.get("temperature_2m", 0)))
        humidity = int(current.get("relative_humidity_2m", 0) or 0)
        code = int(current.get("weather_code", 0) or 0)
        cond = _describe_wmo(code, lang)
        hi = round(float((daily.get("temperature_2m_max") or [temp])[0]))
        lo = round(float((daily.get("temperature_2m_min") or [temp])[0]))

        if lang == "vi":
            where = f" tại {place_label}" if place_label else ""
            resp = (
                f"Hiện tại{where} là {temp}{unit_sym}, {cond}, độ ẩm {humidity}%. "
                f"Hôm nay cao nhất {hi}{unit_sym}, thấp nhất {lo}{unit_sym}."
            )
        elif lang == "ja":
            where = f"{place_label}は" if place_label else "現在"
            resp = (
                f"{where}{temp}{unit_sym}で{cond}、湿度は{humidity}%です。"
                f"最高{hi}{unit_sym}、最低{lo}{unit_sym}の予報です。"
            )
        else:
            where = f" in {place_label}" if place_label else ""
            resp = (
                f"It is currently {temp}{unit_sym} and {cond}{where} with {humidity}% humidity. "
                f"Today's high is {hi}{unit_sym} and low is {lo}{unit_sym}."
            )
        return HookResult(
            handled=True,
            response=resp,
            data={
                "hook_name": "weather",
                "temperature": temp,
                "humidity": humidity,
                "weather_code": code,
                "card": weather_card,
            },
        )
