"""Bounded clarification handoff and reference geometry for layout tests.

SwiftUI owns the actual panel. A worker may resume only after the native
window host acknowledges that the panel is off screen.
"""
import threading
import time

from .overlay import PILL_H, PILL_W, clamp01, unfold_curve

# Geometry. The card is only a little wider than the pill so the morph reads
# as the pill unfolding upward rather than as a second, unrelated window.
CLARIFY_W = 380.0
PAD = 16.0
HEADER_H = 24.0
HEADER_GAP = 12.0
ROW_H = 34.0
ROW_GAP = 7.0
OTHER_H = 30.0
HINT_H = 15.0
FIELD_TEXT_H = 18.0        # the editable line, centred in OTHER_H
CORNER = PILL_H / 2.0      # same radius as the pill: one visual language

# Motion. Slightly slower than the pill's 0.28/0.20 because the card travels
# further; the CURVES are the pill's, so it still reads as the same object.
OPEN_DUR = 0.36
CLOSE_DUR = 0.24
RECT_BLEND = 0.55          # per-frame blend, mirrors overlay.step_width_factor
FRAME_INTERVAL = 1.0 / 60.0

# Content reveal ("print the text elegantly"): elements fade in one after the
# other and rise the last few points into place.
CONTENT_DUR = 0.36         # seconds for the whole staggered reveal
CONTENT_FADE = 0.34        # each element's own fade, as a fraction of it
CONTENT_RISE = 7.0         # points each element travels upward
# The text starts printing while the box is STILL growing. Waiting for the
# box to finish leaves a beat where a full-size empty card just sits there,
# which is exactly what makes a panel feel bolted on rather than unfolded.
CONTENT_GATE = 0.32
CLOSE_GATE_FLOOR = 0.60    # on the way out the text clears first, then the
CLOSE_GATE_FADE = 0.30     # empty box folds back down to the pill

# The worker blocks while the panel is up, so this is also the longest a
# dictation can sit queued behind it. Longer than the 10 s key-capture
# deadline: reading options and choosing takes longer than pressing a key.
CLARIFY_TIMEOUT = 25.0


# ------------------------------------------------------------ pure helpers
# Laid out BOTTOM-UP. The card's bottom edge is pinned to the pill's, so
# bottom-anchored positions stay put while the height animates — the content
# is revealed in place instead of sliding around as the box grows.

def _rows_bottom() -> float:
    return PAD + HINT_H + ROW_GAP + OTHER_H + ROW_GAP


def rows_top(n_options: int) -> float:
    n = max(0, int(n_options))
    if n == 0:
        return _rows_bottom()
    return _rows_bottom() + n * ROW_H + (n - 1) * ROW_GAP


def panel_height(n_options: int) -> float:
    """Total card height for a question with `n_options` option rows."""
    return rows_top(n_options) + HEADER_GAP + HEADER_H + PAD


def option_rects(n_options: int, width: float = CLARIFY_W,
                 height: float = None) -> list:
    """Option row frames, row 0 topmost, inset by PAD."""
    n = max(0, int(n_options))
    base = _rows_bottom()
    return [
        (PAD, base + (n - 1 - i) * (ROW_H + ROW_GAP), width - 2 * PAD, ROW_H)
        for i in range(n)
    ]


def other_rect(n_options: int = 0, width: float = CLARIFY_W,
               height: float = None) -> tuple:
    """Frame of the free-text field, below the last option row."""
    return (PAD, PAD + HINT_H + ROW_GAP, width - 2 * PAD, OTHER_H)


def field_text_rect(ground: tuple) -> tuple:
    """The editable line inside the free-text field's drawn ground.

    An NSTextField lays its text out at the TOP of its frame, so a field sized
    to the whole ground types in the top-left corner. Sizing it to one line and
    centring it in the ground puts the caret where the prompt was.
    """
    gx, gy, gw, gh = ground
    return (gx + 10.0, gy + (gh - FIELD_TEXT_H) / 2.0,
            gw - 20.0, FIELD_TEXT_H)


def title_rect(n_options: int, width: float = CLARIFY_W) -> tuple:
    return (PAD, rows_top(n_options) + HEADER_GAP, width - 2 * PAD, HEADER_H)


def hint_rect(width: float = CLARIFY_W) -> tuple:
    return (PAD, PAD, width - 2 * PAD, HINT_H)


def digit_to_index(ch: str, n_options: int) -> int:
    """'1'..'9' -> a 0-based option index, or -1 when out of range."""
    if not ch or len(ch) != 1 or not ch.isdigit() or ch == "0":
        return -1
    idx = int(ch) - 1
    return idx if 0 <= idx < max(0, int(n_options)) else -1


def morph_rect(p: float, opening: bool, start: tuple, end: tuple) -> tuple:
    """Interpolate the pill rect toward the card rect along the PILL's own
    easing curve, so opening keeps the same slight overshoot."""
    f = unfold_curve(p, opening)
    return tuple(a + (b - a) * f for a, b in zip(start, end))


def blend_rect(prev: tuple, want: tuple, blend: float = RECT_BLEND) -> tuple:
    """Ease the live rect toward the wanted one. Also absorbs a mid-flight
    target change (question 2 having a different option count) without a jump."""
    if prev is None:
        return want
    return tuple(a + (b - a) * blend for a, b in zip(prev, want))


def content_alpha(cp: float, index: int, count: int,
                  fade: float = CONTENT_FADE) -> float:
    """Per-element opacity for the staggered reveal, over content progress."""
    count = max(1, int(count))
    span = max(0.0, 1.0 - fade)
    step = span / (count - 1) if count > 1 else 0.0
    return clamp01((clamp01(cp) - index * step) / fade)


def close_gate(p: float, opening: bool) -> float:
    """Multiplier that empties the card before it shrinks, and holds the text
    hidden until it has nearly finished opening."""
    if opening:
        return clamp01((p - CONTENT_GATE) / (1.0 - CONTENT_GATE))
    return clamp01((p - CLOSE_GATE_FLOOR) / CLOSE_GATE_FADE)


def content_offset(alpha: float, rise: float = CONTENT_RISE) -> float:
    """Points an element is still below its final position."""
    return (1.0 - clamp01(alpha)) * rise


class ClarifyRequest:
    """One clarify round, handed from the worker thread to the main thread.

    The worker fills `questions` and blocks on `done`; the main thread drives
    the panel and calls resolve() exactly once. `done` supplies the
    happens-before edge, so no extra lock is needed for `answers`.
    """

    def __init__(self, questions: list, timeout: float = CLARIFY_TIMEOUT,
                 clock=time.monotonic):
        self.questions = list(questions or [])
        self.answers = []
        self.state = "pending"        # pending|shown|answered|skipped|timeout|cancelled
        self.index = 0                # question currently on screen
        self._clock = clock
        self.deadline = clock() + timeout
        self.timeout = timeout
        self.done = threading.Event()

    def extend_deadline(self) -> None:
        """Give the user a fresh window after each answered question."""
        self.deadline = self._clock() + self.timeout

    def expired(self) -> bool:
        return self._clock() > self.deadline

    def resolve(self, state: str, answers: list = None) -> None:
        """Main thread only. MUST be called only after the panel has finished
        closing — the worker synthesizes Cmd+V as soon as this returns."""
        if self.done.is_set():
            return
        self.state = state
        self.answers = list(answers or [])
        self.done.set()
