#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import logging
import os
import queue
import re
import threading
import time
from typing import Callable, Iterable, List, Optional, Tuple

from .db import normalize_query

logger = logging.getLogger(__name__)

_GREETINGS = ("hey", "hi", "hello", "ok", "okay", "chao", "alo", "hay")

# Consonant classes merged for phoneme matching; the rest is dropped.
_PHONETIC_KEY = str.maketrans(
    {"c": "k", "q": "k", "x": "k", "g": "j", "v": "f", "z": "s"}
)
_VOWELS = frozenset("aeiouy")
# Minimum letters in a candidate phrase before a fuzzy match is considered.
_MIN_FUZZY_LETTERS = 5


def _phonetic_skeleton(text: str) -> str:
    """Consonant skeleton: drop vowels, merge k/c/q/x, g/j, f/v, z/s."""
    letters = re.sub(r"[^a-z]", "", text.translate(_PHONETIC_KEY))
    skeleton: list[str] = []
    for ch in letters:
        if ch in _VOWELS:
            continue
        if not skeleton or skeleton[-1] != ch:
            skeleton.append(ch)
    return "".join(skeleton)


def _soundex(text: str) -> str:
    word = re.sub(r"[^a-z]", "", text)
    if not word:
        return ""
    codes = {
        "b": "1",
        "f": "1",
        "p": "1",
        "v": "1",
        "c": "2",
        "g": "2",
        "j": "2",
        "k": "2",
        "q": "2",
        "s": "2",
        "x": "2",
        "z": "2",
        "d": "3",
        "t": "3",
        "l": "4",
        "m": "5",
        "n": "5",
        "r": "6",
    }
    out: list[str] = []
    prev = codes.get(word[0], "")
    for ch in word[1:]:
        code = codes.get(ch, "")
        if code and code != prev:
            out.append(code)
        if code:
            prev = code
    return word[0].upper() + "".join(out) + "000"


def _within_one_edit(a: str, b: str) -> bool:
    if abs(len(a) - len(b)) > 1:
        return False
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1] <= 1


_BUILTIN_PHONETIC_ALIASES = {
    "victoria": (
        "vic toria",
        "viktoria",
        "viktoriya",
        "victor ia",
        "bictoria",
        "victorian",
    ),
}

_SAMPLE_RATE = 16000
_FRAME_SAMPLES = 1280  # 80 ms at 16 kHz

_WAKE_MODEL_DIRS = (
    "/opt/victoria/models/wake",
    "/var/lib/victoria/models/wake",
    "/var/lib/victoria/models",
    "models/wake",
    os.path.join(
        os.path.dirname(os.path.dirname(os.path.dirname(__file__))), "models", "wake"
    ),
)

_PRESET_WAKE_MODELS: dict[str, tuple[str, ...]] = {
    "alexa": ("alexa_v0.1.onnx", "alexa.onnx"),
    "hey alexa": ("alexa_v0.1.onnx", "alexa.onnx"),
    "hey jarvis": ("hey_jarvis_v0.1.onnx", "hey_jarvis.onnx"),
    "jarvis": ("hey_jarvis_v0.1.onnx", "hey_jarvis.onnx"),
    "hey mycroft": ("hey_mycroft_v0.1.onnx", "hey_mycroft.onnx"),
    "mycroft": ("hey_mycroft_v0.1.onnx", "hey_mycroft.onnx"),
    "hey rhasspy": ("hey_rhasspy_v0.1.onnx", "hey_rhasspy.onnx"),
    "rhasspy": ("hey_rhasspy_v0.1.onnx", "hey_rhasspy.onnx"),
    "hey victoria": ("hey_victoria.onnx", "hey_victoria_v0.1.onnx"),
    "victoria": ("hey_victoria.onnx", "hey_victoria_v0.1.onnx"),
    "hey luna": ("hey_luna.onnx", "hey_luna_v0.1.onnx"),
    "luna": ("hey_luna.onnx", "hey_luna_v0.1.onnx"),
    "hey nova": ("hey_nova.onnx", "hey_nova_v0.1.onnx"),
    "nova": ("hey_nova.onnx", "hey_nova_v0.1.onnx"),
    "hey aria": ("hey_aria.onnx", "hey_aria_v0.1.onnx"),
    "aria": ("hey_aria.onnx", "hey_aria_v0.1.onnx"),
    "hey friday": ("hey_friday.onnx", "hey_friday_v0.1.onnx"),
    "friday": ("hey_friday.onnx", "hey_friday_v0.1.onnx"),
    "hey alice": ("hey_alice.onnx", "hey_alice_v0.1.onnx"),
    "alice": ("hey_alice.onnx", "hey_alice_v0.1.onnx"),
}


def resolve_wake_model(
    phrase: str = "",
    explicit_model_path: str = "",
    search_dirs: Optional[Iterable[str]] = None,
) -> Optional[str]:
    """Resolve an ONNX wake model from an explicit path or a preset phrase."""
    explicit = (explicit_model_path or "").strip()
    if explicit:
        resolved = os.path.abspath(os.path.expanduser(explicit))
        if os.path.isfile(resolved):
            return resolved
        return None

    normalized = normalize_query(phrase or "", strip_diacritics=True)
    if not normalized:
        return None

    slug = normalized.replace(" ", "_")
    candidates: list[str] = list(_PRESET_WAKE_MODELS.get(normalized, ()))
    for name in (f"{slug}.onnx", f"{slug}_v0.1.onnx"):
        if name not in candidates:
            candidates.append(name)

    dirs: list[str] = (
        list(search_dirs) if search_dirs is not None else list(_WAKE_MODEL_DIRS)
    )
    if search_dirs is None:
        try:
            import openwakeword  # type: ignore

            pkg_models = os.path.join(
                os.path.dirname(openwakeword.__file__), "resources", "models"
            )
            if os.path.isdir(pkg_models):
                dirs.append(pkg_models)
        except Exception:
            pass

    for directory in dirs:
        if not directory or not os.path.isdir(directory):
            continue
        for filename in candidates:
            path = os.path.join(directory, filename)
            if os.path.isfile(path):
                return os.path.abspath(path)
    return None


class WakeWordUnavailable(RuntimeError):
    """Raised when the configured wake word engine cannot be started."""


class WakePhraseMatcher:
    """Matches a spoken wake phrase and strips it from the command."""

    def __init__(
        self,
        phrase: str,
        extra_aliases: Optional[Iterable[str]] = None,
    ) -> None:
        self.phrase = (phrase or "").strip()
        normalized = normalize_query(phrase, strip_diacritics=True)
        words = normalized.split()
        core = " ".join(words[1:]) if words and words[0] in _GREETINGS else normalized

        variants = set()
        if normalized:
            variants.add(normalized)
        if core:
            cores = {core}
            if " " not in core and len(core) > 4:
                cores.add(f"{core[:2]} {core[2:]}")
                cores.add(f"{core[:3]} {core[3:]}")
            cores.update(_BUILTIN_PHONETIC_ALIASES.get(core, ()))
            for split_core in cores:
                variants.add(split_core)
                for greeting in _GREETINGS:
                    variants.add(f"{greeting} {split_core}")
        for alias in extra_aliases or ():
            norm_alias = normalize_query(alias, strip_diacritics=True)
            if norm_alias:
                variants.add(norm_alias)
        self._variants = sorted(
            (variant for variant in variants if variant),
            key=len,
            reverse=True,
        )
        # Fuzzy keys tolerate Whisper spelling the phrase differently
        # ("vic toria", "Viktoriya", "Bictoria").
        self._core_skeleton = _phonetic_skeleton(core)
        self._core_soundex = _soundex(core)
        self._fuzzy_enabled = len(re.sub(r"[^a-z]", "", core)) >= _MIN_FUZZY_LETTERS

    def add_alias(self, alias: str) -> Optional[str]:
        norm = normalize_query(alias, strip_diacritics=True)
        if not norm or norm in self._variants:
            return None
        self._variants.append(norm)
        self._variants.sort(key=len, reverse=True)
        return norm

    def learn_alias_from_sample(
        self, transcript: str, expected_suffix: str = ""
    ) -> Optional[str]:
        """Extract what Whisper heard for the wake prefix and learn it."""
        norm_tx = normalize_query(transcript, strip_diacritics=True)
        if not norm_tx:
            return None
        norm_suffix = normalize_query(expected_suffix, strip_diacritics=True)
        learned: Optional[str] = None
        if not norm_suffix:
            learned = norm_tx
        else:
            idx = norm_tx.find(norm_suffix)
            if idx > 0:
                learned = norm_tx[:idx].strip()
            else:
                suffix_words = norm_suffix.split()
                tx_words = norm_tx.split()
                if len(tx_words) > len(suffix_words):
                    learned = " ".join(tx_words[: len(tx_words) - len(suffix_words)])
        if not learned or len(learned.split()) > 5:
            return None
        return self.add_alias(learned) or learned

    @property
    def is_configured(self) -> bool:
        return bool(self._variants)

    def extract(self, text: str) -> Optional[str]:
        """Return the text after the wake phrase, or None when it is absent."""
        normalized = normalize_query(text, strip_diacritics=True)
        for variant in self._variants:
            if normalized == variant:
                return ""
            if normalized.startswith(variant + " "):
                return self._strip_words(text, len(variant.split()))
        if self._fuzzy_enabled:
            return self._extract_fuzzy(text, normalized)
        return None

    @staticmethod
    def _strip_words(text: str, phrase_words: int) -> Optional[str]:
        if phrase_words <= 0:
            return text.strip()
        consumed = 0
        for match in re.finditer(r"\S+", text):
            token_words = re.sub(r"[^\w\s]", "", match.group(0)).split()
            if not token_words:
                continue
            consumed += len(token_words)
            if consumed >= phrase_words:
                return text[match.end() :].lstrip(" ,.:;!?-").rstrip(" ,.;:!?").strip()
        return None

    def _extract_fuzzy(self, text: str, normalized: str) -> Optional[str]:
        """Phonetic fallback for a wake phrase Whisper spelled differently."""
        words = normalized.split()
        if not words or words[0] not in _GREETINGS:
            return None
        core_words = words[1:]
        # Prefer the longest candidate: "vic toria" must swallow both words.
        for take in range(min(3, len(core_words)), 0, -1):
            candidate = " ".join(core_words[:take])
            if len(re.sub(r"[^a-z]", "", candidate)) < _MIN_FUZZY_LETTERS:
                continue
            skeleton = _phonetic_skeleton(candidate)
            soundex = _soundex(candidate)
            if (
                len(skeleton) >= 2
                and skeleton[:2] == self._core_skeleton[:2]
                and soundex[:2] == self._core_soundex[:2]
                and _within_one_edit(skeleton, self._core_skeleton)
                and _within_one_edit(soundex, self._core_soundex)
            ):
                return self._strip_words(text, take + 1)
        return None


def enrollment_prompts_for(phrase: str) -> List[Tuple[str, str]]:
    clean = (phrase or "hey victoria").strip() or "hey victoria"
    display = " ".join(w.capitalize() for w in clean.split())
    return [
        (display, ""),
        (display, ""),
        (
            f"{display}, remind me to buy clothes in 2 hours",
            "remind me to buy clothes in 2 hours",
        ),
    ]


class WakeWordListener:
    """Runs openWakeWord inference on a background thread."""

    def __init__(
        self,
        model_path: str,
        threshold: float = 0.5,
        on_detect: Optional[Callable[[float], None]] = None,
        cooldown_seconds: float = 3.0,
    ) -> None:
        resolved = os.path.abspath(os.path.expanduser(model_path or ""))
        if not resolved or not os.path.isfile(resolved):
            raise WakeWordUnavailable(f"wake word model not found: {model_path}")

        try:
            import numpy as np
            from openwakeword.model import Model
        except Exception as exc:
            raise WakeWordUnavailable(
                "openwakeword is not installed; install the brain wake extra"
            ) from exc

        try:
            import inspect

            params = inspect.signature(Model.__init__).parameters
            kwargs: dict[str, object] = {}
            if "wakeword_models" in params:
                kwargs["wakeword_models"] = [resolved]
            else:
                kwargs["wakeword_model_paths"] = [resolved]
            if "inference_framework" in params:
                kwargs["inference_framework"] = "onnx"
            model = Model(**kwargs)
        except Exception as exc:
            raise WakeWordUnavailable(f"failed to load wake word model: {exc}") from exc

        self._np = np
        self._model = model
        self._threshold = threshold
        self._on_detect = on_detect
        self._cooldown_seconds = cooldown_seconds
        self._last_detect = 0.0
        self._queue: queue.Queue[bytes] = queue.Queue(maxsize=64)
        self._running = True
        self._thread = threading.Thread(
            target=self._run,
            name="victoria-wake",
            daemon=True,
        )
        self._thread.start()
        logger.info("Wake word listener started with %s", resolved)

    def feed(self, pcm_bytes: bytes) -> None:
        if not self._running or not pcm_bytes:
            return
        try:
            self._queue.put_nowait(pcm_bytes)
        except queue.Full:
            pass

    def _run(self) -> None:
        np = self._np
        raw_buf = bytearray()
        frame_bytes = _FRAME_SAMPLES * 2

        while self._running:
            try:
                chunk = self._queue.get(timeout=0.5)
            except queue.Empty:
                continue
            if not chunk:
                continue

            try:
                raw_buf.extend(chunk)
                while self._running and len(raw_buf) >= frame_bytes:
                    frame = np.frombuffer(
                        memoryview(raw_buf)[:frame_bytes], dtype=np.int16
                    ).copy()
                    del raw_buf[:frame_bytes]
                    rms = float(np.sqrt(np.mean(frame.astype(np.float32) ** 2)))
                    scores = self._model.predict(frame)
                    if not scores or rms < 120.0:
                        continue

                    confidence = max(float(score) for score in scores.values())
                    now = time.monotonic()
                    if (
                        confidence >= self._threshold
                        and now - self._last_detect >= self._cooldown_seconds
                    ):
                        self._last_detect = now
                        raw_buf.clear()
                        while not self._queue.empty():
                            try:
                                self._queue.get_nowait()
                            except queue.Empty:
                                break
                        reset_fn = getattr(self._model, "reset", None)
                        if callable(reset_fn):
                            reset_fn()
                        logger.info("Wake word detected (confidence: %.2f)", confidence)
                        if self._on_detect:
                            try:
                                self._on_detect(confidence)
                            except Exception:
                                logger.warning(
                                    "Wake word callback failed", exc_info=True
                                )
            except Exception:
                logger.warning("Wake word inference failed", exc_info=True)
                time.sleep(0.05)

    def stop(self) -> None:
        self._running = False
        try:
            self._queue.put_nowait(b"")
        except queue.Full:
            pass
        if self._thread is not threading.current_thread():
            self._thread.join(timeout=1.0)


_CYRILLIC_TO_LATIN = str.maketrans(
    {
        "а": "a",
        "б": "b",
        "в": "v",
        "г": "g",
        "д": "d",
        "е": "e",
        "ё": "yo",
        "ж": "zh",
        "з": "z",
        "и": "i",
        "й": "y",
        "к": "k",
        "л": "l",
        "м": "m",
        "н": "n",
        "о": "o",
        "п": "p",
        "р": "r",
        "с": "s",
        "т": "t",
        "у": "u",
        "ф": "f",
        "х": "kh",
        "ц": "ts",
        "ч": "ch",
        "ш": "sh",
        "щ": "shch",
        "ъ": "",
        "ы": "y",
        "ь": "",
        "э": "e",
        "ю": "yu",
        "я": "ya",
    }
)


def _romanize_wake_phrase(phrase: str) -> str:
    """Normalize a wake phrase (including Vietnamese/Cyrillic) for BPE KWS."""
    raw = (phrase or "").strip().lower().translate(_CYRILLIC_TO_LATIN)
    cleaned = normalize_query(raw, strip_diacritics=True)
    cleaned = re.sub(r"[^a-z0-9\s]", " ", cleaned)
    return " ".join(cleaned.split()).upper()


def _find_sherpa_model_files(directory: str) -> Optional[dict[str, str]]:
    if not directory or not os.path.isdir(directory):
        return None
    entries = sorted(os.listdir(directory))
    tokens = os.path.join(directory, "tokens.txt")
    bpe_model = os.path.join(directory, "bpe.model")
    if not os.path.isfile(tokens) or not os.path.isfile(bpe_model):
        return None

    def _pick(prefix: str) -> Optional[str]:
        int8 = [f for f in entries if f.startswith(prefix) and f.endswith(".int8.onnx")]
        if int8:
            return os.path.join(directory, int8[0])
        fp32 = [f for f in entries if f.startswith(prefix) and f.endswith(".onnx")]
        if fp32:
            return os.path.join(directory, fp32[0])
        return None

    encoder = _pick("encoder")
    decoder = _pick("decoder")
    joiner = _pick("joiner")
    if not (encoder and decoder and joiner):
        return None
    return {
        "dir": os.path.abspath(directory),
        "tokens": os.path.abspath(tokens),
        "bpe_model": os.path.abspath(bpe_model),
        "encoder": os.path.abspath(encoder),
        "decoder": os.path.abspath(decoder),
        "joiner": os.path.abspath(joiner),
    }


def resolve_sherpa_kws_dir(
    explicit_path: str = "",
    search_dirs: Optional[Iterable[str]] = None,
) -> Optional[str]:
    """Locate a Sherpa-ONNX Zipformer KWS model directory."""
    explicit = (explicit_path or "").strip()
    if explicit:
        expanded = os.path.abspath(os.path.expanduser(explicit))
        if _find_sherpa_model_files(expanded):
            return expanded

    dirs = list(search_dirs) if search_dirs is not None else list(_WAKE_MODEL_DIRS)
    for base in dirs:
        if not base or not os.path.isdir(base):
            continue
        if _find_sherpa_model_files(base):
            return os.path.abspath(base)
        for entry in sorted(os.listdir(base)):
            sub = os.path.join(base, entry)
            if os.path.isdir(sub) and _find_sherpa_model_files(sub):
                return os.path.abspath(sub)
    return None


class SherpaWakeWordListener:
    """Open-vocabulary streaming wake word detector powered by Sherpa-ONNX KWS."""

    def __init__(
        self,
        model_dir: str,
        phrases: Iterable[str],
        threshold: float = 0.45,
        keywords_score: float = 1.0,
        on_detect: Optional[Callable[[float], None]] = None,
        cooldown_seconds: float = 2.5,
    ) -> None:
        files = _find_sherpa_model_files(model_dir)
        if not files:
            raise WakeWordUnavailable(
                f"Sherpa KWS model directory invalid: {model_dir}"
            )

        try:
            import numpy as np
            import sentencepiece as spm
            import sherpa_onnx
        except Exception as exc:
            raise WakeWordUnavailable(
                "sherpa-onnx and sentencepiece are required for Sherpa KWS"
            ) from exc

        normalized_phrases: list[str] = []
        for raw in phrases:
            for part in str(raw or "").split(","):
                norm = _romanize_wake_phrase(part)
                if norm and norm not in normalized_phrases:
                    normalized_phrases.append(norm)
        if not normalized_phrases:
            raise WakeWordUnavailable("no valid wake phrases for Sherpa KWS")

        import tempfile

        sp = spm.SentencePieceProcessor()
        sp.load(files["bpe_model"])
        kw_lines: list[str] = []
        for phrase in normalized_phrases:
            toks = sp.encode(phrase, out_type=str)
            if toks:
                label = phrase.replace(" ", "_")
                kw_lines.append(f"{' '.join(toks)} @{label}")
        if not kw_lines:
            raise WakeWordUnavailable("failed to tokenize wake phrases for Sherpa KWS")

        fd, kw_path = tempfile.mkstemp(prefix="victoria_kws_", suffix=".txt")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                fh.write("\n".join(kw_lines) + "\n")
            kws_threshold = max(0.1, min(0.8, float(threshold)))
            spotter = sherpa_onnx.KeywordSpotter(
                tokens=files["tokens"],
                encoder=files["encoder"],
                decoder=files["decoder"],
                joiner=files["joiner"],
                keywords_file=kw_path,
                num_threads=2,
                sample_rate=int(_SAMPLE_RATE),
                keywords_score=float(keywords_score),
                keywords_threshold=kws_threshold,
            )
            stream = spotter.create_stream()
        except Exception as exc:
            raise WakeWordUnavailable(
                f"failed to initialize Sherpa KWS: {exc}"
            ) from exc
        finally:
            try:
                os.unlink(kw_path)
            except OSError:
                pass

        self._np = np
        self._spotter = spotter
        self._stream = stream
        self._on_detect = on_detect
        self._cooldown_seconds = cooldown_seconds
        self._last_detect = 0.0
        self._queue: queue.Queue[bytes] = queue.Queue(maxsize=64)
        self._running = True
        self._thread = threading.Thread(
            target=self._run,
            name="victoria-sherpa-wake",
            daemon=True,
        )
        self._thread.start()
        logger.info(
            "Sherpa KWS wake listener started (%s) with phrases: %s",
            os.path.basename(files["dir"]),
            ", ".join(normalized_phrases),
        )

    def feed(self, pcm_bytes: bytes) -> None:
        if not self._running or not pcm_bytes:
            return
        try:
            self._queue.put_nowait(pcm_bytes)
        except queue.Full:
            pass

    def _run(self) -> None:
        np = self._np
        while self._running:
            try:
                chunk = self._queue.get(timeout=0.5)
            except queue.Empty:
                continue
            if not chunk:
                continue
            try:
                samples = (
                    np.frombuffer(chunk, dtype=np.int16).astype(np.float32) / 32768.0
                )
                if samples.size == 0:
                    continue
                self._stream.accept_waveform(_SAMPLE_RATE, samples)
                while self._running and self._spotter.is_ready(self._stream):
                    self._spotter.decode_stream(self._stream)
                    keyword = (self._spotter.get_result(self._stream) or "").strip()
                    if keyword:
                        now = time.monotonic()
                        self._spotter.reset_stream(self._stream)
                        while not self._queue.empty():
                            try:
                                self._queue.get_nowait()
                            except queue.Empty:
                                break
                        if now - self._last_detect >= self._cooldown_seconds:
                            self._last_detect = now
                            logger.info("Wake word detected (sherpa: %s)", keyword)
                            if self._on_detect:
                                try:
                                    self._on_detect(1.0)
                                except Exception:
                                    logger.warning(
                                        "Wake word callback failed", exc_info=True
                                    )
                        break
            except Exception:
                logger.warning("Sherpa wake inference failed", exc_info=True)
                time.sleep(0.05)

    def stop(self) -> None:
        self._running = False
        try:
            self._queue.put_nowait(b"")
        except queue.Full:
            pass
        if self._thread is not threading.current_thread():
            self._thread.join(timeout=1.0)
