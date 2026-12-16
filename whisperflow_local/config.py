"""Persistent JSON configuration: hotkeys, language, LLM, dictionary, app rules."""
import json
import os
import threading

from . import paths
from .inference import HINT_MODES, PRESETS

OUTPUT_LANGUAGES = {
    "auto": None,
    "en": "English",
    "zh-Hant": "Traditional Chinese (Hong Kong usage)",
    "zh-Hans": "Simplified Chinese",
}

# Old five-profile installs map onto the two surviving modes.
_PROFILE_MIGRATION = {
    "Raw": "Verbatim", "Clean": "Verbatim", "Message": "Verbatim",
    "Email": "Structured", "Notes": "Structured",
}

DEFAULTS = {
    # Push-to-talk: hold this key to record (pynput key name, e.g. alt_r, cmd_r, f18)
    "ptt_key": "alt_r",
    # Hands-free toggle combo (pynput GlobalHotKeys syntax)
    "toggle_hotkey": "<cmd>+<shift>+d",
    # HOLD this instead of the bare ptt_key to dictate a content-generation
    # request (the LLM writes the text rather than transcribing it). Same
    # grammar as toggle_hotkey, but held, and its trigger may itself be a
    # modifier. Empty string disables generation.
    "generate_hotkey": "<shift>+<alt_r>",
    # ASR language mode: auto | yue | en | mixed
    "language": "auto",
    # Final text language, independent of ASR language and UI language.
    # "auto" preserves the spoken language, including code-switching.
    "output_language": "auto",
    # ASR engine selection (mirrors llm_backend):
    #   "qwen3"      = remote Qwen3-ASR (vLLM /v1/audio/transcriptions) primary +
    #                  local SenseVoice fallback + circuit breaker (see asr_router.py).
    #   "sensevoice" = SenseVoice only; the remote is never contacted.
    "asr_engine": "sensevoice",
    # Only used when the user selects a private Qwen3-ASR server.
    "qwen_asr_url": "http://127.0.0.1:8800/v1",
    "qwen_asr_model": "Qwen3-ASR-0.6B",
    # Optional bearer token. WHISPERFLOW_QWEN_ASR_API_KEY takes precedence.
    "qwen_asr_api_key": "",
    # Fast-fail an unreachable box on connect; generous read cap for one-shot
    # transcription so a legitimately-working request is never cut off.
    "qwen_asr_connect_timeout": 1.5,
    "qwen_asr_total_timeout": 60.0,
    "qwen_asr_temperature": 0.0,
    "speech_hints": "smart",
    "llm_enabled": True,
    # LLM backend selection is fixed to the private remote. A remote failure
    # degrades to deterministic cleanup; the app never constructs Ollama.
    "llm_backend": "remote",
    "vllm_url": "http://127.0.0.1:18804/v1",
    "vllm_model": "Qwen3.8-Flash-Next-FP8",
    # Optional bearer token. WHISPERFLOW_VLLM_API_KEY takes precedence.
    "vllm_api_key": "",
    # Allow a sleeping remote to load, but fail fast on an unreachable network.
    "vllm_connect_timeout": 2.0,
    "vllm_ttft_timeout": 45.0,
    "vllm_total_timeout": 300.0,
    "vllm_max_tokens": 4096,
    "vllm_preset": "auto",
    "vllm_temperature": 0.2,
    "vllm_top_p": 0.9,
    "vllm_top_k": 0,  # zero omits this server-specific extension
    # Reasoning-effort budget for reasoning-capable remotes (e.g. DeepSeek-V4).
    # "none" disables the chain-of-thought — essential for dictation latency:
    # with reasoning on, an utterance can take 6-60 s and the answer arrives in
    # the reasoning channel. Empty string omits the field for servers that
    # reject it. enable_thinking (Qwen) is sent separately and is ignored here.
    "vllm_reasoning_effort": "none",
    # After this many consecutive fallbacks, pin to local; re-probe the remote
    # after fallback_cooldown seconds (auto-retry).
    "fallback_threshold": 2,
    "fallback_cooldown": 30.0,
    # Formatting profile, chosen from the menu and never overridden:
    #   "Verbatim"   = keep the spoken wording; the LLM only repunctuates,
    #                  drops fillers/stutters and fixes ASR homophones.
    #   "Structured" = understand the utterance and re-emit it as structured
    #                  written text in the spoken or selected output language.
    "profile": "Verbatim",
    "copy_only": False,
    # Land the result as a fast burst of keystrokes instead of one paste, so
    # dictation reads as typing. Characters/second for short utterances; a long
    # one widens the bursts to stay inside injector.TYPING_MAX_SECONDS.
    "typing_effect": True,
    "typing_cps": 60.0,
    "sounds": True,
    # Output punctuation on/off (applies after ASR + LLM formatting)
    "punctuation": True,
    # Convert output to Hong Kong traditional characters (OpenCC s2hk)
    "traditional_hk": True,
    # UI language: auto (follow macOS) | en | zh-HK
    "ui_language": "auto",
    "theme": "prism",
    "appearance": "system",
    "motion": "system",
    # Custom dictionary: replacements applied to transcripts before formatting
    "dictionary": [
        {"from": "whisper flow", "to": "WhisperFlow"},
    ],
    # Bare hotword terms (no replacement): bias the LLM prompt and, for ASR
    # engines with context biasing, the recognizer itself
    "hotwords": [],
    "onboarded": False,
}

_lock = threading.Lock()


class Config:
    """Thread-safe config store backed by a JSON file."""

    def __init__(self, path: str = paths.CONFIG_PATH):
        self.path = path
        self.data = dict(DEFAULTS)
        self.load()

    def load(self) -> None:
        with _lock:
            if os.path.exists(self.path):
                try:
                    os.chmod(self.path, 0o600)
                except OSError:
                    pass
                try:
                    with open(self.path, "r", encoding="utf-8") as f:
                        stored = json.load(f)
                    merged = dict(DEFAULTS)
                    merged.update(stored)
                    # Migrate legacy local/auto installs to the remote-only route.
                    merged["llm_backend"] = "remote"
                    merged.pop("ollama_url", None)
                    merged.pop("ollama_model", None)
                    # Five profiles collapsed to two. An un-migrated legacy
                    # value would match no menu item: every checkmark would go
                    # dark and format_text would silently pass text through.
                    merged["profile"] = _PROFILE_MIGRATION.get(
                        merged.get("profile"), merged.get("profile"))
                    if merged.get("profile") not in ("Verbatim", "Structured"):
                        merged["profile"] = DEFAULTS["profile"]
                    if merged.get("output_language") not in OUTPUT_LANGUAGES:
                        merged["output_language"] = DEFAULTS["output_language"]
                    for key, choices in (("speech_hints", HINT_MODES), ("vllm_preset", PRESETS)):
                        if merged[key] not in choices:
                            merged[key] = DEFAULTS[key]
                    # Per-app rules are gone: the menu choice is authoritative.
                    merged.pop("app_rules", None)
                    self.data = merged
                except (json.JSONDecodeError, OSError):
                    # Corrupt config: keep defaults, do not crash the app.
                    self.data = dict(DEFAULTS)

    def update(self, changes: dict) -> None:
        """Publish a group of settings only after its private file is replaced."""
        with _lock:
            paths.ensure_dirs()
            data = {**self.data, **changes}
            tmp = self.path + ".tmp"
            try:
                fd = os.open(tmp, os.O_CREAT | os.O_TRUNC | os.O_WRONLY, 0o600)
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    os.fchmod(f.fileno(), 0o600)
                    json.dump(data, f, ensure_ascii=False, indent=2, allow_nan=False)
                os.replace(tmp, self.path)
                self.data = data
            finally:
                if os.path.exists(tmp):
                    os.remove(tmp)

    def save(self) -> None:
        self.update({})

    def get(self, key: str):
        return self.data.get(key, DEFAULTS.get(key))

    def set(self, key: str, value) -> None:
        self.update({key: value})
