#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Offline everyday utility hooks: calculator, unit converter, random, dismissal."""

from __future__ import annotations

import ast
import math
import operator
import random
import re
from typing import Any, Callable, Optional

from ..db import normalize_query
from ..i18n import detect_language
from .base import BaseHook, HookResult

_BIN_OPS: dict[type[ast.operator], Callable[[float, float], float]] = {
    ast.Add: operator.add,
    ast.Sub: operator.sub,
    ast.Mult: operator.mul,
    ast.Div: operator.truediv,
    ast.Mod: operator.mod,
    ast.Pow: operator.pow,
}
_UNARY_OPS: dict[type[ast.unaryop], Callable[[float], float]] = {
    ast.UAdd: operator.pos,
    ast.USub: operator.neg,
}


def _safe_eval_expr(expr: str) -> Optional[float]:
    try:
        node = ast.parse(expr, mode="eval")
    except SyntaxError:
        return None

    def _eval(n: ast.AST) -> float:
        if isinstance(n, ast.Expression):
            return _eval(n.body)
        if isinstance(n, ast.Constant) and isinstance(n.value, (int, float)):
            return float(n.value)
        if isinstance(n, ast.UnaryOp) and type(n.op) in _UNARY_OPS:
            return _UNARY_OPS[type(n.op)](_eval(n.operand))
        if isinstance(n, ast.BinOp) and type(n.op) in _BIN_OPS:
            left = _eval(n.left)
            right = _eval(n.right)
            if isinstance(n.op, ast.Pow) and abs(right) > 100:
                raise ValueError("exponent too large")
            return _BIN_OPS[type(n.op)](left, right)
        raise ValueError("unsupported expression")

    try:
        result = _eval(node)
    except ZeroDivisionError:
        return math.nan
    except Exception:
        return None
    if math.isinf(result):
        return None
    return result


def _format_number(val: float) -> str:
    if abs(val - round(val)) < 1e-9:
        return str(int(round(val)))
    return f"{val:.4f}".rstrip("0").rstrip(".")


_WORD_OPS = (
    (r"\b(?:multiplied by|times|nhan voi|nhan)\b", "*"),
    (r"\b(?:divided by|over|chia cho|chia)\b", "/"),
    (r"\b(?:plus|cong voi|cong)\b", "+"),
    (r"\b(?:minus|tru di|tru)\b", "-"),
    (r"\b(?:to the power of|mu)\b", "**"),
    (r"[×x](?=\s*\d)", "*"),
    (r"÷", "/"),
)

_PERCENT_RE = re.compile(
    r"(\d+(?:\.\d+)?)\s*(?:%|percent|phan tram)\s*(?:of|cua)\s*(\d+(?:\.\d+)?)",
    re.IGNORECASE,
)
_SQRT_RE = re.compile(
    r"(?:square root of|sqrt of|can bac hai cua|can bac 2 cua)\s*(\d+(?:\.\d+)?)",
    re.IGNORECASE,
)

# Linear unit factors relative to base unit within each category.
_UNIT_ALIASES: dict[str, tuple[str, str, float]] = {
    # Length (base: meter)
    "km": ("length", "km", 1000.0),
    "kilometer": ("length", "km", 1000.0),
    "kilometers": ("length", "km", 1000.0),
    "kilometre": ("length", "km", 1000.0),
    "kilometres": ("length", "km", 1000.0),
    "mi": ("length", "miles", 1609.344),
    "mile": ("length", "miles", 1609.344),
    "miles": ("length", "miles", 1609.344),
    "dam": ("length", "dặm", 1609.344),
    "m": ("length", "m", 1.0),
    "meter": ("length", "m", 1.0),
    "meters": ("length", "m", 1.0),
    "metre": ("length", "m", 1.0),
    "metres": ("length", "m", 1.0),
    "met": ("length", "m", 1.0),
    "cm": ("length", "cm", 0.01),
    "centimeter": ("length", "cm", 0.01),
    "centimeters": ("length", "cm", 0.01),
    "ft": ("length", "feet", 0.3048),
    "foot": ("length", "feet", 0.3048),
    "feet": ("length", "feet", 0.3048),
    "in": ("length", "inches", 0.0254),
    "inch": ("length", "inches", 0.0254),
    "inches": ("length", "inches", 0.0254),
    # Weight (base: gram)
    "kg": ("weight", "kg", 1000.0),
    "kilogram": ("weight", "kg", 1000.0),
    "kilograms": ("weight", "kg", 1000.0),
    "can": ("weight", "kg", 1000.0),
    "g": ("weight", "g", 1.0),
    "gram": ("weight", "g", 1.0),
    "grams": ("weight", "g", 1.0),
    "lb": ("weight", "lbs", 453.59237),
    "lbs": ("weight", "lbs", 453.59237),
    "pound": ("weight", "lbs", 453.59237),
    "pounds": ("weight", "lbs", 453.59237),
    "oz": ("weight", "oz", 28.349523),
    "ounce": ("weight", "oz", 28.349523),
    "ounces": ("weight", "oz", 28.349523),
    # Volume (base: liter)
    "l": ("volume", "L", 1.0),
    "liter": ("volume", "L", 1.0),
    "liters": ("volume", "L", 1.0),
    "litre": ("volume", "L", 1.0),
    "litres": ("volume", "L", 1.0),
    "lit": ("volume", "L", 1.0),
    "ml": ("volume", "ml", 0.001),
    "gal": ("volume", "gallons", 3.785411784),
    "gallon": ("volume", "gallons", 3.785411784),
    "gallons": ("volume", "gallons", 3.785411784),
    # Temperature (handled specially)
    "c": ("temp", "°C", 1.0),
    "celsius": ("temp", "°C", 1.0),
    "do c": ("temp", "°C", 1.0),
    "f": ("temp", "°F", 1.0),
    "fahrenheit": ("temp", "°F", 1.0),
    "do f": ("temp", "°F", 1.0),
}

_UNIT_KEYS = sorted(_UNIT_ALIASES.keys(), key=len, reverse=True)
_UNIT_ALT = "|".join(re.escape(u) for u in _UNIT_KEYS)
_CONVERT_RE = re.compile(
    rf"(-?\d+(?:\.\d+)?)\s*(?:degrees?\s+)?({_UNIT_ALT})\s+"
    rf"(?:to|in|into|sang|ra|bang bao nhieu)\s+(?:degrees?\s+)?({_UNIT_ALT})\b",
    re.IGNORECASE,
)


class MathUnitHook(BaseHook):
    """Offline calculator and unit converter."""

    @property
    def name(self) -> str:
        return "math_unit"

    def _extract_math_expr(self, folded: str) -> Optional[str]:
        expr = folded
        expr = re.sub(
            r"^(?:what(?:'s| is)|calculate|compute|tinh|ket qua cua)\s+",
            "",
            expr,
            flags=re.IGNORECASE,
        )
        expr = re.sub(r"\s*(?:bang bao nhieu|la bao nhieu|equals)\s*$", "", expr)
        for pat, sym in _WORD_OPS:
            expr = re.sub(pat, f" {sym} ", expr, flags=re.IGNORECASE)
        expr = expr.strip(" ?.!=")
        if not re.fullmatch(r"[\d\.\+\-\*/\(\)\s%]+", expr):
            return None
        if not re.search(r"[\+\-\*/]", expr):
            return None
        if not re.search(r"\d", expr):
            return None
        return expr

    def can_handle(self, query: str) -> bool:
        folded = normalize_query(query, strip_diacritics=True)
        if _CONVERT_RE.search(folded):
            return True
        if (
            _PERCENT_RE.search(query)
            or _PERCENT_RE.search(folded)
            or _SQRT_RE.search(folded)
        ):
            return True
        return (
            self._extract_math_expr(query.strip()) is not None
            or self._extract_math_expr(folded) is not None
        )

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        folded = normalize_query(query, strip_diacritics=True)
        lang = (
            "vi"
            if any(
                k in folded
                for k in (
                    "bang bao nhieu",
                    "phan tram",
                    "can bac",
                    "nhan",
                    "chia",
                    "cong",
                    "tru",
                    "sang",
                    "do c",
                    "do f",
                )
            )
            else str(
                (context.get("language") if context else None) or detect_language(query)
            )
            .split("-")[0]
            .lower()
        )

        # 1. Unit conversion.
        m_conv = _CONVERT_RE.search(folded)
        if m_conv:
            val = float(m_conv.group(1))
            src_key = m_conv.group(2).lower()
            dst_key = m_conv.group(3).lower()
            src_cat, src_lbl, src_fac = _UNIT_ALIASES[src_key]
            dst_cat, dst_lbl, dst_fac = _UNIT_ALIASES[dst_key]
            if src_cat != dst_cat:
                return HookResult(handled=False)
            if src_cat == "temp":
                if src_lbl == dst_lbl:
                    out_val = val
                elif src_lbl == "°C":
                    out_val = val * 9.0 / 5.0 + 32.0
                else:
                    out_val = (val - 32.0) * 5.0 / 9.0
            else:
                out_val = (val * src_fac) / dst_fac
            src_s = _format_number(val)
            dst_s = _format_number(round(out_val, 2))
            if lang == "vi":
                resp = f"{src_s} {src_lbl} bằng khoảng {dst_s} {dst_lbl}."
            elif lang == "ja":
                resp = f"{src_s} {src_lbl}は約{dst_s} {dst_lbl}です。"
            else:
                resp = f"{src_s} {src_lbl} is about {dst_s} {dst_lbl}."
            return HookResult(handled=True, response=resp, data={"value": out_val})

        # 2. Percentage.
        m_pct = _PERCENT_RE.search(query) or _PERCENT_RE.search(folded)
        if m_pct:
            pct = float(m_pct.group(1))
            base = float(m_pct.group(2))
            res = (pct / 100.0) * base
            ans = _format_number(res)
            if lang == "vi":
                resp = f"{_format_number(pct)}% của {_format_number(base)} là {ans}."
            else:
                resp = f"{_format_number(pct)}% of {_format_number(base)} is {ans}."
            return HookResult(handled=True, response=resp, data={"result": res})

        # 3. Square root.
        m_sqrt = _SQRT_RE.search(folded)
        if m_sqrt:
            val = float(m_sqrt.group(1))
            res = math.sqrt(val)
            ans = _format_number(round(res, 4))
            if lang == "vi":
                resp = f"Căn bậc hai của {_format_number(val)} là {ans}."
            else:
                resp = f"The square root of {_format_number(val)} is {ans}."
            return HookResult(handled=True, response=resp, data={"result": res})

        # 4. Arithmetic expression.
        expr = self._extract_math_expr(query.strip()) or self._extract_math_expr(folded)
        if expr is not None:
            res = _safe_eval_expr(expr)
            if res is not None:
                if math.isnan(res):
                    msg = {
                        "vi": "Không thể chia cho 0.",
                        "ja": "0で割ることはできません。",
                    }.get(lang, "You can't divide by zero.")
                    return HookResult(handled=True, response=msg)
                ans = _format_number(round(res, 4))
                if lang == "vi":
                    resp = f"Kết quả là {ans}."
                elif lang == "ja":
                    resp = f"答えは{ans}です。"
                else:
                    resp = f"The answer is {ans}."
                return HookResult(handled=True, response=resp, data={"result": res})

        return HookResult(handled=False)


_COIN_RE = re.compile(
    r"\b(flip a coin|toss a coin|coin flip|tung dong xu)\b|コインを投げ",
    re.IGNORECASE,
)
_DICE_RE = re.compile(
    r"\b(?:roll (?:a |(\d+) )?(?:dice|die|d(\d+))|tung (?:(\d+) )?xuc xac)\b|サイコロを振",
    re.IGNORECASE,
)
_RAND_RE = re.compile(
    r"\b(?:random number|pick a number|chon so ngau nhien)\b.*?\b(?:between|from|tu)\s+(\d+)\s+(?:and|to|den)\s+(\d+)\b",
    re.IGNORECASE,
)
_DISMISS_PHRASES = frozenset(
    {
        "thanks",
        "thank you",
        "thanks victoria",
        "thank you victoria",
        "that's all",
        "thats all",
        "never mind",
        "nevermind",
        "nothing",
        "no thanks",
        "goodbye",
        "bye",
        "cam on",
        "cam on nhe",
        "cam on victoria",
        "thoi",
        "khong co gi",
        "het roi",
        "tam biet",
        "ありがとう",
        "ありがとうございます",
        "さようなら",
        "もういいよ",
    }
)


class QuickActionHook(BaseHook):
    """Handles coin flips, dice rolls, random numbers, and polite dismissal."""

    @property
    def name(self) -> str:
        return "quick_action"

    def can_handle(self, query: str) -> bool:
        folded = normalize_query(query, strip_diacritics=True).strip()
        if folded in _DISMISS_PHRASES or query.strip() in _DISMISS_PHRASES:
            return True
        return bool(
            _COIN_RE.search(query)
            or _COIN_RE.search(folded)
            or _DICE_RE.search(query)
            or _DICE_RE.search(folded)
            or _RAND_RE.search(folded)
        )

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        folded = normalize_query(query, strip_diacritics=True).strip()
        lang = (
            "vi"
            if any(
                k in folded
                for k in (
                    "tung ",
                    "chon so",
                    "cam on",
                    "thoi",
                    "khong co gi",
                    "het roi",
                    "tam biet",
                )
            )
            else str(
                (context.get("language") if context else None) or detect_language(query)
            )
            .split("-")[0]
            .lower()
        )
        if any(ch in query for ch in ("コ", "サ", "あ", "さ", "も")):
            lang = "ja"

        if folded in _DISMISS_PHRASES or query.strip() in _DISMISS_PHRASES:
            reply = {
                "vi": "Không có gì!",
                "ja": "どういたしまして。",
            }.get(lang, "You're welcome.")
            return HookResult(
                handled=True,
                response=reply,
                data={"end_conversation": True},
            )

        if _COIN_RE.search(query) or _COIN_RE.search(folded):
            is_heads = random.choice((True, False))
            if lang == "vi":
                resp = "Mặt ngửa." if is_heads else "Mặt sấp."
            elif lang == "ja":
                resp = "表です。" if is_heads else "裏です。"
            else:
                resp = "It landed on heads." if is_heads else "It landed on tails."
            return HookResult(
                handled=True,
                response=resp,
                data={"coin": "heads" if is_heads else "tails"},
            )

        m_dice = _DICE_RE.search(folded) or _DICE_RE.search(query)
        if m_dice:
            count_raw = m_dice.group(1) or m_dice.group(3)
            sides_raw = m_dice.group(2)
            count = max(1, min(10, int(count_raw) if count_raw else 1))
            sides = max(2, min(100, int(sides_raw) if sides_raw else 6))
            rolls = [random.randint(1, sides) for _ in range(count)]
            if count == 1:
                if lang == "vi":
                    resp = f"Kết quả xúc xắc là {rolls[0]}."
                elif lang == "ja":
                    resp = f"サイコロの結果は{rolls[0]}です。"
                else:
                    resp = f"You rolled a {rolls[0]}."
            else:
                joined = ", ".join(str(r) for r in rolls)
                total = sum(rolls)
                if lang == "vi":
                    resp = f"Kết quả là {joined}, tổng cộng {total}."
                elif lang == "ja":
                    resp = f"結果は{joined}、合計{total}です。"
                else:
                    resp = f"You rolled {joined}, for a total of {total}."
            return HookResult(handled=True, response=resp, data={"rolls": rolls})

        m_rand = _RAND_RE.search(folded)
        if m_rand:
            lo, hi = int(m_rand.group(1)), int(m_rand.group(2))
            if lo > hi:
                lo, hi = hi, lo
            val = random.randint(lo, hi)
            if lang == "vi":
                resp = f"Số ngẫu nhiên là {val}."
            elif lang == "ja":
                resp = f"ランダムな数字は{val}です。"
            else:
                resp = f"Your random number is {val}."
            return HookResult(handled=True, response=resp, data={"number": val})

        return HookResult(handled=False)
