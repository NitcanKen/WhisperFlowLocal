"""Main-thread interface to the native studio. The UI only sees public fields."""
import ctypes
import json
from pathlib import Path
import queue
import subprocess
import sys
import traceback

from . import i18n, launchagent, permissions
from .keycap import pretty_combo, pretty_key
from .inference import HINT_MODES


CHOICES = {
    "profile": ("Verbatim", "Structured"),
    "language": ("auto", "yue", "en", "mixed"),
    "output_language": ("auto", "en", "zh-Hant", "zh-Hans"),
    "ui_language": ("auto", "en", "zh-HK"),
    "asr_engine": ("sensevoice", "qwen3"),
    "theme": ("prism", "ink", "tape"),
    "appearance": ("system", "light", "dark"),
    "motion": ("system", "reduced"),
    "speech_hints": HINT_MODES,
}
SWITCHES = ("llm_enabled", "punctuation", "copy_only", "typing_effect", "sounds",
            "traditional_hk", "onboarded")


def preference_snapshot(config):
    """Explicit allowlist. API keys, server addresses and arbitrary settings stay in Python."""
    values = {key: config.get(key) for key in (*CHOICES, *SWITCHES, "vllm_model",
                                                "qwen_asr_model", "typing_cps", "vllm_preset")}
    zh = i18n.is_chinese()

    def compact(label):
        for name, symbol in (("Option", "⌥"), ("Command", "⌘"), ("Control", "⌃"), ("Shift", "⇧")):
            for english, chinese in (("Right", "右"), ("Left", "左")):
                label = label.replace(f"{english} {symbol} {name}", (chinese if zh else english) + " " + symbol)
        return label

    values.update(
        zh=zh, ptt=compact(pretty_key(config.get("ptt_key"))),
        toggle=compact(pretty_combo(config.get("toggle_hotkey"))),
        generate=compact(pretty_combo(config.get("generate_hotkey"))),
        login=launchagent.is_enabled(), **permissions.summary(),
        words=[{"source": pair["from"], "replacement": pair["to"]}
               for pair in config.get("dictionary") or []]
              + [{"source": word, "replacement": ""} for word in config.get("hotwords") or []],
    )
    return values


def edit_word(config, source, replacement, *, remove=False):
    """A term without a replacement is a hotword. A pair is a dictionary rule."""
    source, replacement = source.strip(), replacement.strip()
    if not source:
        return False
    key = "dictionary" if replacement else "hotwords"
    entries = list(config.get(key) or [])
    item = {"from": source, "to": replacement} if replacement else source
    if remove:
        if item not in entries:
            return False
        entries.remove(item)
    elif item in entries:
        return False
    else:
        if replacement:
            entries = [row for row in entries if row["from"] != source]
        entries.append(item)
    config.set(key, entries)
    return True


def change_words(config, selected, *, new=None):
    """Edit or remove exact pairs together. Do not match a newer replacement."""
    chosen = {(row["source"], row["replacement"]) for row in selected}
    pairs, terms = config.get("dictionary"), config.get("hotwords")
    kept = {"dictionary": [p for p in pairs if (p["from"], p["to"]) not in chosen],
            "hotwords": [w for w in terms if (w, "") not in chosen]}
    count = len(pairs) + len(terms) - sum(map(len, kept.values()))
    if not count:
        return 0
    if new is not None:
        source, replacement = new["source"].strip(), new["replacement"].strip()
        if not source or count != 1:
            return 0
        if replacement:
            if any(p["from"] == source for p in kept["dictionary"]):
                return 0
            kept["dictionary"].append({"from": source, "to": replacement})
        elif source not in kept["hotwords"]:
            kept["hotwords"].append(source)
        else:
            return 0
    config.update(kept)
    return count


def _json(value):
    return json.dumps(value, ensure_ascii=False, allow_nan=False).encode()


_CALLBACK = ctypes.CFUNCTYPE(None, ctypes.c_char_p)


class NativeStudio:
    def __init__(self, config, tick, *, testing=False):
        if getattr(sys, "frozen", False):
            library = Path(sys._MEIPASS) / "WhisperFlowUI.dylib"
        else:
            root = Path(__file__).resolve().parents[1]
            if "--studio-host" not in sys.argv:
                subprocess.run([str(root / "scripts/build_ui.sh")], cwd=root, check=True)
            library = root / "build" / "WhisperFlowUI.dylib"
        self.lib = ctypes.CDLL(str(library))
        self.lib.wf_install.argtypes = [ctypes.c_char_p, _CALLBACK, ctypes.c_int32]
        self.lib.wf_install.restype = ctypes.c_int32
        self.lib.wf_update.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
        self.lib.wf_update.restype = ctypes.c_int32
        self.lib.wf_level.argtypes = [ctypes.c_float]
        self.lib.wf_level.restype = None
        self.events = queue.SimpleQueue()
        self.tick = tick
        self._ticking = False
        self._callback = _CALLBACK(self._receive)
        if not self.lib.wf_install(_json(preference_snapshot(config)), self._callback, int(testing)):
            raise RuntimeError("Cannot initialize the native WhisperFlow studio")

    def _receive(self, payload):
        # Avoid re-entering SwiftUI while a view is publishing a change.
        if payload is not None:
            self.events.put(json.loads(payload))
        elif not self._ticking:
            self._ticking = True
            try:
                self.tick()
            except Exception:
                traceback.print_exc()
            finally:
                self._ticking = False

    def send(self, key, value=None):
        if not self.lib.wf_update(key.encode(), _json(value)):
            raise RuntimeError(f"Studio rejected {key}")

    def level(self, value):
        self.lib.wf_level(float(value))
