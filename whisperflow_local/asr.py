"""Speech backends for the live remote-primary and local-only routes.

ASRRouter keeps SenseVoice and its detector resident in both modes. The
older ASREngine facade can also switch to a locally installed Qwen model.
"""
import gc
import os
from pathlib import Path
import re
import threading

import requests

from .applog import log
from .textproc import strip_sensevoice_tags


class ASRUnavailable(Exception):
    """Raised when a remote ASR backend cannot be reached, times out, or returns
    a malformed response. `ASRRouter` treats it as 'remote failed, fall back'."""

# SPEC language modes -> SenseVoice language argument.
# SenseVoice handles intra-sentence code-switching natively in auto mode,
# so Mixed maps to auto; yue/en force a primary language.
LANGUAGE_MAP = {
    "auto": "auto",
    "mixed": "auto",
    "yue": "yue",
    "en": "en",
}

# SPEC language modes -> Qwen3-ASR language names (None = auto-detect;
# Qwen3-ASR code-switches natively, so Mixed also maps to auto). Used by the
# LOCAL on-device Qwen3ASREngine (the qwen_asr package wants full names).
QWEN_LANGUAGE_MAP = {
    "auto": None,
    "mixed": None,
    "yue": "Cantonese",
    "en": "English",
}

# SPEC language modes -> the REMOTE vLLM `/v1/audio/transcriptions` `language`
# field, which is Whisper-style ISO codes (NOT Qwen's full names) — the endpoint
# rejects "Cantonese" outright. There is no distinct Cantonese code, and forcing
# "zh" drifts the output toward Mandarin (食飯 -> 吃饭), whereas auto-detect yields
# the cleanest Cantonese + code-switching (verified live). So only English is
# forced; auto/mixed/yue omit the field and let the model auto-detect.
VLLM_ASR_LANGUAGE_MAP = {
    "auto": None,
    "mixed": None,
    "yue": None,
    "en": "en",
}

ENGINES = ("sensevoice", "qwen3")


def _release_memory() -> None:
    """Return freed model memory to the OS (MPS keeps a private pool)."""
    gc.collect()
    try:
        import torch
        if torch.backends.mps.is_available():
            torch.mps.empty_cache()
    except Exception:
        pass


def _cached_model(repo, fallback, *extra):
    """Use a complete local ModelScope download even when the hub is offline."""
    root = Path(os.environ.get("MODELSCOPE_CACHE") or "~/.cache/modelscope").expanduser()
    folder = root / "iic" / repo
    required = ("configuration.json", "config.yaml", "model.pt", "am.mvn", *extra)
    if all((folder / name).is_file() for name in required):
        return str(folder)
    return fallback


class SenseVoiceEngine:
    """Lazy-loading wrapper around funasr AutoModel(SenseVoiceSmall)."""

    name = "sensevoice"

    def __init__(self):
        self._model = None
        self._lock = threading.Lock()

    def ensure_loaded(self, progress_cb=None) -> None:
        with self._lock:
            if self._model is not None:
                return
            if progress_cb:
                progress_cb("Loading SenseVoiceSmall (downloads on first run)…")
            from funasr import AutoModel

            self._model = AutoModel(
                model=_cached_model("SenseVoiceSmall", "iic/SenseVoiceSmall",
                                    "tokens.json", "chn_jpn_yue_eng_ko_spectok.bpe.model"),
                vad_model=_cached_model("speech_fsmn_vad_zh-cn-16k-common-pytorch", "fsmn-vad"),
                vad_kwargs={"max_single_segment_time": 30000},
                device="cpu",
                disable_update=True,
            )

    def unload(self) -> None:
        with self._lock:
            self._model = None
        _release_memory()

    def has_speech(self, audio) -> bool:
        """Use the resident FSMN detector before a remote request.

        Only a clear negative should suppress recognition. If local preload
        failed or the detector is unavailable, remote ASR must still work.
        """
        if not audio.any():
            return False
        model = self._model
        if model is None:
            return True
        try:
            rows = model.inference(audio, model=model.vad_model, kwargs=model.vad_kwargs,
                                   disable_pbar=True, cache={})
            return not rows or any(row["value"] for row in rows)
        except Exception as exc:
            log("vad", f"detector unavailable ({type(exc).__name__})")
            return True

    def transcribe(self, wav_path: str, language: str = "auto",
                   context: list = None) -> str:
        """context is accepted for interface parity; SenseVoice has no
        contextual biasing, so it is ignored here."""
        self.ensure_loaded()
        result = self._model.generate(
            input=wav_path,
            cache={},
            language=LANGUAGE_MAP.get(language, "auto"),
            use_itn=True,
            batch_size_s=60,
            merge_vad=True,
            merge_length_s=15,
        )
        if not result:
            return ""
        raw = " ".join(seg.get("text", "") for seg in result)
        return strip_sensevoice_tags(raw)


class Qwen3ASREngine:
    """Qwen3-ASR-1.7B via the qwen-asr package: better Cantonese accuracy
    and native context biasing (the vocabulary list goes straight into the
    recognizer)."""

    name = "qwen3"
    MODEL_ID = "Qwen/Qwen3-ASR-1.7B"

    def __init__(self):
        self._model = None
        self._lock = threading.Lock()

    def ensure_loaded(self, progress_cb=None) -> None:
        with self._lock:
            if self._model is not None:
                return
            if progress_cb:
                progress_cb("Loading Qwen3-ASR-1.7B (downloads on first run)…")
            import torch
            from qwen_asr import Qwen3ASRModel

            kwargs = {}
            if torch.backends.mps.is_available():
                kwargs = {"dtype": torch.bfloat16, "device_map": "mps"}
            try:
                self._model = Qwen3ASRModel.from_pretrained(
                    self.MODEL_ID, max_inference_batch_size=1, **kwargs
                )
            except Exception:
                if not kwargs:
                    raise
                log("asr", "Qwen3-ASR MPS load failed — retrying on CPU")
                self._model = Qwen3ASRModel.from_pretrained(
                    self.MODEL_ID, max_inference_batch_size=1
                )

    def unload(self) -> None:
        with self._lock:
            self._model = None
        _release_memory()

    def transcribe(self, wav_path: str, language: str = "auto",
                   context: list = None) -> str:
        self.ensure_loaded()
        results = self._model.transcribe(
            wav_path,
            context=", ".join(context) if context else "",
            language=QWEN_LANGUAGE_MAP.get(language),
        )
        if not results:
            return ""
        return (results[0].text or "").strip()


class RemoteQwenASRBackend:
    """Remote Qwen3-ASR over an OpenAI-compatible transcription endpoint.

    Send audio and optional decode-time hints as multipart form fields.
    The timeout pair limits connection setup and inactivity while reading.
    Raise ASRUnavailable on transport or protocol failure for local fallback.
    """

    name = "qwen3"

    def __init__(self, base_url: str, model: str,
                 connect_timeout: float = 1.0, total_timeout: float = 30.0,
                 api_key: str = "", temperature: float = 0):
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.connect_timeout = connect_timeout
        self.total_timeout = total_timeout
        self.api_key = (api_key or "").strip()
        self.temperature = temperature
        self._http = requests.Session()

    @classmethod
    def from_config(cls, config):
        def get(key):
            return config.get("qwen_asr_" + key)
        return cls(get("url"), get("model"), get("connect_timeout"), get("total_timeout"),
                   api_key=os.environ.get("WHISPERFLOW_QWEN_ASR_API_KEY") or get("api_key"),
                   temperature=get("temperature"))

    def _auth_headers(self) -> dict:
        if not self.api_key:
            return {}
        return {"Authorization": f"Bearer {self.api_key}"}

    def _form_data(self, language: str, context: list) -> dict:
        """Build the multipart text fields. `context` (the selected terms) goes
        into `prompt` for native decode-time biasing; language maps via
        VLLM_ASR_LANGUAGE_MAP (omit the field for auto-detection)."""
        data = {"model": self.model, "response_format": "json",
                "temperature": str(self.temperature)}
        lang = VLLM_ASR_LANGUAGE_MAP.get(language)
        if lang:
            data["language"] = lang
        if context:
            prompt = ", ".join(str(t).strip() for t in context if str(t).strip())
            if prompt:
                data["prompt"] = prompt
        return data

    def _parse_response(self, resp) -> str:
        """Validate the HTTP response and extract the transcript, or raise
        ASRUnavailable so the router falls back — never a fabricated transcript."""
        if resp.status_code != 200:
            raise ASRUnavailable(
                f"Qwen3-ASR HTTP {resp.status_code}"
            )
        try:
            body = resp.json()
        except ValueError as exc:  # malformed JSON body
            raise ASRUnavailable(
                "Qwen3-ASR invalid JSON response"
            ) from exc
        if not isinstance(body, dict) or not isinstance(body.get("text"), str):
            raise ASRUnavailable("Qwen3-ASR response missing transcript text")
        # Some Qwen servers expose the decoder's language prefix in the text.
        return re.sub(r"^language\s+[^<\n]{1,80}<asr_text>\s*", "",
                      body["text"].strip(), count=1, flags=re.I)

    def transcribe(self, wav_path: str, language: str = "auto",
                   context: list = None) -> str:
        with open(wav_path, "rb") as f:
            return self.transcribe_bytes(f.read(), language, context)

    def transcribe_bytes(self, audio, language="auto", context=None):
        try:
            resp = self._http.post(
                f"{self.base_url}/audio/transcriptions",
                allow_redirects=False,
                files={"file": ("audio.wav", audio, "audio/wav")},
                data=self._form_data(language, context),
                headers=self._auth_headers(),
                timeout=(self.connect_timeout, self.total_timeout),
            )
        except requests.RequestException as exc:
            raise ASRUnavailable(
                f"Qwen3-ASR unreachable/slow: {exc.__class__.__name__}"
            ) from exc
        return self._parse_response(resp)

    def ping(self) -> bool:
        try:
            response = requests.get(
                f"{self.base_url}/models", headers=self._auth_headers(),
                timeout=self.connect_timeout + 2, allow_redirects=False,
            )
            return response.status_code == 200
        except requests.RequestException:
            return False


class ASREngine:
    """Facade: routes to the configured engine, falls back to SenseVoice."""

    def __init__(self, engine: str = "sensevoice"):
        self._engines = {"sensevoice": SenseVoiceEngine(),
                         "qwen3": Qwen3ASREngine()}
        self._name = engine if engine in self._engines else "sensevoice"
        self.loading = False

    @property
    def engine_name(self) -> str:
        return self._name

    def set_engine(self, name: str) -> None:
        """Select an engine and unload the others — only one model stays
        resident (16 GB machines cannot hold both plus Ollama)."""
        if name not in self._engines:
            return
        self._name = name
        for other_name, other in self._engines.items():
            if other_name != name:
                other.unload()

    def _active(self, progress_cb=None):
        """Load the selected engine, degrading to SenseVoice on failure."""
        engine = self._engines[self._name]
        try:
            engine.ensure_loaded(progress_cb)
            return engine
        except Exception as exc:
            if self._name == "sensevoice":
                raise
            log("asr", f"{self._name} load FAILED ({exc}) — "
                       "falling back to SenseVoice")
            self._name = "sensevoice"
            fallback = self._engines["sensevoice"]
            fallback.ensure_loaded(progress_cb)
            return fallback

    def ensure_loaded(self, progress_cb=None) -> None:
        self.loading = True
        try:
            self._active(progress_cb)
        finally:
            self.loading = False

    def transcribe(self, wav_path: str, language: str = "auto",
                   context: list = None) -> str:
        return self._active().transcribe(wav_path, language, context)
