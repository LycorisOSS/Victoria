#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from .manager import I18nManager, detect_language, get_i18n, t

__all__ = [
    "I18nManager",
    "get_i18n",
    "t",
    "detect_language",
]
