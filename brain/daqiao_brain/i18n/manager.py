#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import logging
import re
from pathlib import Path
from typing import Any, Dict, List, Optional

from ..db import normalize_query

logger = logging.getLogger(__name__)


_JP_CHAR_RE = re.compile(r"[\u3040-\u309f\u30a0-\u30ff\u4e00-\u9faf]")
_VI_CHAR_RE = re.compile(
    r"[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]",
    re.IGNORECASE,
)
_VI_KEYWORD_RE = re.compile(
    r"\b(?:"
    + "|".join(
        re.escape(kw)
        for kw in (
            "bat",
            "tat",
            "mo",
            "dong",
            "den",
            "dieu hoa",
            "may lanh",
            "phong",
            "khoa",
            "nhiet do",
            "do am",
            "gio",
            "phat nhac",
            "phat bai",
            "chuyen bai",
            "tam dung",
            "ban la ai",
        )
    )
    + r")\b"
)


def detect_language(query: str) -> str:
    """Detect if query is primarily Japanese, Vietnamese, or English."""
    if _JP_CHAR_RE.search(query):
        return "ja"

    if _VI_CHAR_RE.search(query):
        return "vi"

    folded = normalize_query(query, strip_diacritics=True)
    if folded and _VI_KEYWORD_RE.search(folded):
        return "vi"

    return "en"


class I18nManager:
    """Modular translation manager that loads fragmented locale JSON files."""

    def __init__(
        self,
        custom_locales_dir: Optional[str] = None,
        default_lang: str = "en",
    ):
        self._locales: Dict[str, Dict[str, Any]] = {}
        self._language_names: Dict[str, str] = {}
        self._default_lang = (
            default_lang.lower().split("-")[0] if default_lang else "en"
        )

        # 1. Load built-in locales from package
        builtin_dir = Path(__file__).parent / "locales"
        self._load_from_dir(builtin_dir)

        # 2. Load custom user/distro locales if provided
        if custom_locales_dir:
            self._load_from_dir(Path(custom_locales_dir))

    @property
    def default_language(self) -> str:
        return self._default_lang

    @default_language.setter
    def default_language(self, lang: str) -> None:
        if lang:
            self._default_lang = lang.lower().split("-")[0]

    def set_default_language(self, lang: str) -> None:
        self.default_language = lang

    def load_custom_directory(self, custom_locales_dir: str) -> None:
        if custom_locales_dir:
            self._load_from_dir(Path(custom_locales_dir))

    def _load_from_dir(self, directory: Path) -> None:
        if not directory.is_dir():
            return
        for file in directory.glob("*.json"):
            lang = file.stem.lower()
            try:
                with open(file, "r", encoding="utf-8") as f:
                    data = json.load(f)
                    if not isinstance(data, dict):
                        continue
                    lang_name = data.get("language")
                    if isinstance(lang_name, str) and lang_name.strip():
                        self._language_names[lang] = lang_name.strip()
                    if lang not in self._locales:
                        self._locales[lang] = {}
                    self._deep_merge(self._locales[lang], data)
            except Exception as e:
                logger.warning("Failed to load locale file %s: %s", file, e)

    def _deep_merge(self, base: Dict[str, Any], update: Dict[str, Any]) -> None:
        for k, v in update.items():
            if isinstance(v, dict) and isinstance(base.get(k), dict):
                self._deep_merge(base[k], v)
            else:
                base[k] = v

    def get_available_languages(self) -> List[str]:
        return sorted(list(self._locales.keys()))

    def get_language_names(self) -> Dict[str, str]:
        return {
            lang: self._language_names.get(lang, lang)
            for lang in self.get_available_languages()
        }

    def t(self, key: str, lang: Optional[str] = None, **kwargs: Any) -> str:
        """Translate a dotted key with optional formatting arguments."""
        lang_code = lang.lower().split("-")[0] if lang else self._default_lang

        # 1. Primary lookup in requested language
        template = self._lookup(self._locales.get(lang_code, {}), key)

        # 2. Fallback to default configured language
        if template is None and lang_code != self._default_lang:
            template = self._lookup(self._locales.get(self._default_lang, {}), key)

        # 3. Universal fallback to English if not found
        if template is None and lang_code != "en" and self._default_lang != "en":
            template = self._lookup(self._locales.get("en", {}), key)

        if template is None:
            return key

        try:
            return template.format(**kwargs)
        except KeyError:
            # Tolerant fallback if extra kwargs missing
            res = template
            for k, v in kwargs.items():
                res = res.replace(f"{{{k}}}", str(v))
            return res

    def _lookup(self, root: Dict[str, Any], key: str) -> Optional[str]:
        parts = key.split(".")
        curr: Any = root
        for p in parts:
            if not isinstance(curr, dict) or p not in curr:
                return None
            curr = curr[p]
        return str(curr) if isinstance(curr, (str, int, float)) else None


# Global singleton instance
_default_i18n: Optional[I18nManager] = None


def get_i18n(
    custom_locales_dir: Optional[str] = None,
    default_lang: Optional[str] = None,
) -> I18nManager:
    global _default_i18n
    if _default_i18n is None:
        _default_i18n = I18nManager(
            custom_locales_dir=custom_locales_dir,
            default_lang=default_lang or "vi",
        )
    else:
        if default_lang:
            _default_i18n.set_default_language(default_lang)
        if custom_locales_dir:
            _default_i18n.load_custom_directory(custom_locales_dir)
    return _default_i18n


def t(key: str, lang: Optional[str] = None, **kwargs: Any) -> str:
    """Convenience shortcut to translate using global I18nManager."""
    return get_i18n().t(key, lang=lang, **kwargs)
