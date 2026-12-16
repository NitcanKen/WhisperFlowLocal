"""Client-side policies. No model identifiers, addresses or vocabulary in defaults."""
import math
import time
from collections import deque
from contextlib import contextmanager

PRESETS = ("auto", "fast", "balanced", "quality", "custom")
HINT_MODES = ("smart", "all", "off")
SMART_LIMIT = 24
FULL_LIMIT = 100


def speech_hints(terms, mode, *, recent=(), app=""):
    """Select only declared terms. Never copy adjacent history text into a prompt.

    Keep the user's order (including newest terms at the end). If over budget,
    reserve space for new terms, then prefer terms actually used in this app.
    """
    if mode == "off":
        return []
    clean = {}
    for word in terms:
        term = word.strip()
        if (term and len(term) <= 80 and term.isprintable()
                and not any(x in term for x in ("<|", "|>", "<asr_text>"))):
            clean.setdefault(term.casefold(), term)
    limit, budget = (FULL_LIMIT, 2048) if mode == "all" else (SMART_LIMIT, 640)
    size = sum(len(term) + 2 for term in clean.values())
    if len(clean) <= limit and size <= budget:
        return list(clean.values())
    keys = list(clean)
    ranked = list(reversed(keys))
    if mode == "smart":
        samples = [(row["app"], row["formatted"][:2048].casefold()) for row in recent]
        def score(key):
            return sum((4 if app and name == app else 1) * (2 if i < 8 else 1)
                       for i, (name, text) in enumerate(samples) if key in text)
        ranked[4:] = sorted(ranked[4:], key=score, reverse=True)
    chosen = set()
    for key in ranked:
        cost = len(clean[key]) + 2
        if cost <= budget:
            chosen.add(key)
            budget -= cost
        if len(chosen) == limit:
            break
    return [v for k, v in clean.items() if k in chosen]


def looks_like_glossary(text, hints):
    """Flag a list copied in prompt order, including partial glossary echoes.

    A match calls for another recognition pass without context, never a
    substitution. Normal mentions of one or two terms are left untouched.
    """
    if len(hints) < 4 or len(text) > 4096:
        return False

    def normalize(value):
        return "".join(c for c in value.casefold() if c.isalnum())

    result = normalize(text)
    if len(result) < 8:
        return False
    matched = count = pos = 0
    for word in hints:
        key = normalize(word)
        if not key:
            continue
        start = result.find(key, pos)
        if start >= 0:
            count += 1
            matched += len(key)
            pos = start + len(key)
    return count >= 4 and matched >= 0.85 * len(result)


def generation_options(task, text, ceiling, preset, temperature, top_p, top_k):
    """Choose per-call sampling and output budget, always respecting the user's cap."""
    if preset == "auto":
        if task in ("write", "translate") or len(text) > 700:
            preset = "quality"
        elif task == "cleanup" and len(text) < 120:
            preset = "fast"
        else:
            preset = "balanced"
    structured_json = task in ("cleanup", "plan")
    if preset == "custom":
        options = {"max_tokens": ceiling, "temperature": 0 if structured_json else temperature}
        if not structured_json:
            options["top_p"] = top_p
            if top_k:
                options["top_k"] = top_k
        return options
    limit = {"fast": 1024, "balanced": 2048, "quality": 4096}[preset]
    # Short JSON cleanup replies need space for both the text and an edit list.
    # Long dictations must not be cut down to a short-form preset's budget.
    if task == "cleanup":
        budget = max({"fast": 384, "balanced": 768, "quality": 1024}[preset],
                     256 + 2 * len(text.encode("utf-8")))
    elif task == "plan":
        budget = 768
    elif task == "write":
        budget = limit
    else:
        budget = max(limit, 256 + 2 * len(text.encode("utf-8")))
    temp = {"structured": 0.2, "translate": 0.1, "write": 0.5}.get(task, 0)
    options = {"max_tokens": min(ceiling, budget), "temperature": temp}
    if temp:
        options["top_p"] = 0.9
    return options


class Timings:
    """Worker-owned rolling statistics. Keep only durations and flags in memory."""
    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.rows = deque(maxlen=100)
        self.current = {}

    def begin(self):
        self.current = {}
        self.started = self.clock()

    @contextmanager
    def measure(self, stage):
        start = self.clock()
        try:
            yield
        finally:
            elapsed = self.clock() - start
            self.current[stage] = self.current.get(stage, 0) + elapsed

    def finish(self, failed=False):
        row = self.current
        row["total"] = max(0, self.clock() - self.started - row.pop("questions", 0))
        row["failed"] = failed or bool(row.get("failed"))
        self.rows.append(row.copy())
        return self.snapshot()

    def snapshot(self):
        result = {"count": len(self.rows), "fallback": sum(bool(r.get("fallback")) for r in self.rows),
                  "failed": sum(bool(r.get("failed")) for r in self.rows), "stages": {}}
        for stage in ("asr", "ai", "delivery", "total"):
            values = sorted(round(r[stage] * 1000) for r in self.rows if stage in r)
            if values:
                result["stages"][stage] = [values[math.ceil(q * len(values)) - 1] for q in (0.5, 0.95)]
        return result
