"""Reference waveform geometry and easing math. Native rendering lives in native/."""
import math

N_BARS = 36                    # history depth used by legacy helpers/tests
STRAND_POINTS = 24             # samples per strand across the pill
PILL_W, PILL_H = 300.0, 44.0
BOTTOM_MARGIN = 96.0

FRAME_INTERVAL = 1.0 / 60.0    # self-driven render timer
OPEN_DUR = 0.28                # seconds, book unfolds
CLOSE_DUR = 0.20               # seconds, book folds shut
ALPHA_RAMP = 0.30              # alpha reaches 1 over the first 30% of p
BACK_S = 1.1                   # easeOutBack tension → ~4.5% overshoot
WIDTH_BLEND = 0.55             # per-frame blend toward the easing curve
PHASE_RATE = 30.0              # phase units per second (matches old tick=1)

STRAND_LEFT_PAD = 34.0         # clears the recording-dot zone
STRAND_RIGHT_PAD = 16.0
SEPIA_STRANDS = 7
GOLD_STRANDS = 3
STRAND_COUNT = SEPIA_STRANDS + GOLD_STRANDS
LEVEL_FLOOR = 0.05             # bundle stays gently alive in silence
AMP_FRAC = 0.4                 # max fan-out as a fraction of pill height
TAPER_EXP = 0.6                # end-taper window sharpness

# Perceptual response: raw mic levels sit low (~0.1–0.3) at normal speaking
# volume, so a linear map barely fans the bundle out. A soft noise gate then
# gain + gamma lifts conversational levels into a strong visual swing while
# true silence (raw <= gate) stays converged.
LEVEL_GATE = 0.04
LEVEL_GAIN = 3.6
LEVEL_GAMMA = 0.55

# ---------------------------------------------------------- pure helpers

def clamp01(x: float) -> float:
    return max(0.0, min(1.0, float(x)))


def push_history(history: list, level: float, n: int = N_BARS) -> list:
    """Scroll the waveform: append the newest level, keep the last n."""
    out = list(history) + [clamp01(level)]
    return out[-n:] if len(out) > n else out


def display_heights(history: list, n: int = N_BARS) -> list:
    """Left-pad with zeros so the waveform grows in from the right."""
    h = list(history)[-n:]
    return [0.0] * (n - len(h)) + h


def shimmer_heights(n: int, t: float) -> list:
    """Low-amplitude travelling wave for the processing state (0..1)."""
    return [
        0.10 + 0.10 * (1.0 + math.sin(t * 0.22 + i * 0.55)) / 2.0
        for i in range(n)
    ]


def ease_out_back(p: float, s: float = BACK_S) -> float:
    """Decelerating ease that overshoots 1.0 slightly (~4.5% at s=1.1)."""
    u = clamp01(p) - 1.0
    return 1.0 + (s + 1.0) * u * u * u + s * u * u


def ease_in_cubic(p: float) -> float:
    p = clamp01(p)
    return p * p * p


def unfold_curve(p: float, opening: bool) -> float:
    """Width factor (0..~1.05) along the open or close easing curve."""
    if opening:
        return ease_out_back(p)
    return 1.0 - ease_in_cubic(1.0 - clamp01(p))


def step_width_factor(prev: float, p: float, opening: bool,
                      blend: float = WIDTH_BLEND) -> float:
    """Blend the width factor toward the active curve.

    Direction reversals switch curves; blending instead of snapping keeps
    the pill width continuous (no visible jump) across the switch.
    """
    return prev + (unfold_curve(p, opening) - prev) * blend


def unfold_width(factor: float, w_min: float = PILL_H,
                 w_max: float = PILL_W) -> float:
    """Pill width for a width factor; overshoot may exceed w_max briefly."""
    return w_min + (w_max - w_min) * max(0.0, factor)


def unfold_alpha(p: float) -> float:
    """Fade in over the first ALPHA_RAMP of progress (and out, reversed)."""
    return clamp01(p / ALPHA_RAMP)


def advance_progress(p: float, dt: float, opening: bool,
                     open_dur: float = OPEN_DUR,
                     close_dur: float = CLOSE_DUR) -> float:
    """Step the unfold progress by real elapsed time, clamped to 0..1."""
    if opening:
        return min(1.0, p + dt / open_dur)
    return max(0.0, p - dt / close_dur)


def response_curve(level: float, gain: float = LEVEL_GAIN,
                   gamma: float = LEVEL_GAMMA,
                   gate: float = LEVEL_GATE) -> float:
    """Map a raw mic level to a perceptual fan-out amount (0..1).

    Below the gate → 0 (true silence stays converged); above it, the level
    is rescaled, gained and gamma-lifted so conversational volume produces
    a large, visible swing without needing to shout. Monotonic and bounded.
    """
    x = clamp01(level)
    if x <= gate:
        return 0.0
    x = (x - gate) / (1.0 - gate)
    return clamp01((x * gain) ** gamma)


def smooth_levels(levels: list, window: int = 3) -> list:
    """Centred moving average; preserves length, clamps to 0..1."""
    vals = [clamp01(v) for v in levels]
    if window <= 1 or len(vals) < 2:
        return vals
    half = window // 2
    out = []
    for i in range(len(vals)):
        lo, hi = max(0, i - half), min(len(vals), i + half + 1)
        seg = vals[lo:hi]
        out.append(sum(seg) / len(seg))
    return out


def _frac(x: float) -> float:
    return x - math.floor(x)


def strand_params(k: int) -> tuple:
    """Deterministic personality for strand k: (phase, freq, amp, speed).

    Derived from the index with irrational multipliers so strands stay
    visually distinct and weave across each other — no randomness, so
    every run and every frame sequence is reproducible.
    """
    phase = k * 2.399963  # golden angle, radians
    freq = 0.8 + 0.5 * _frac(k * 0.618034)
    amp = 0.6 + 0.5 * _frac(k * 0.381966)
    speed = 0.7 + 0.6 * _frac(k * 0.5 + 0.25)
    return (phase, freq, amp, speed)


def end_taper(i: int, n: int, exp: float = TAPER_EXP) -> float:
    """0..1 window that pinches the bundle to a point at both ends."""
    if n < 2:
        return 0.0
    return math.sin(math.pi * (i / (n - 1.0))) ** exp


def strand_points(levels: list, t: float, width: float, height: float,
                  amp_scale: float, params: tuple) -> list:
    """Sample one strand of the bundle: [(x, y), ...].

    The envelope (level × end-taper) scales each strand's sine wander, so
    all strands converge onto the centreline in silence and at both ends,
    and fan out / cross while speaking. amp_scale (the unfold progress)
    flattens the whole bundle during the book open/close.
    """
    n = len(levels)
    x0, x1 = STRAND_LEFT_PAD, float(width) - STRAND_RIGHT_PAD
    if n < 2 or (x1 - x0) < 20.0:
        return []
    phase, freq, amp_mult, speed = params
    mid = float(height) / 2.0
    amp = AMP_FRAC * float(height) * clamp01(amp_scale) * amp_mult
    y_lo, y_hi = 2.0, float(height) - 2.0
    pts = []
    for i, raw in enumerate(levels):
        env = max(LEVEL_FLOOR, clamp01(raw)) * end_taper(i, n)
        x = x0 + (x1 - x0) * (i / (n - 1.0))
        y = mid + amp * env * math.sin(0.55 * freq * i + 0.18 * speed * t
                                       + phase)
        pts.append((x, min(y_hi, max(y_lo, y))))
    return pts


def catmull_rom_beziers(points: list) -> list:
    """Cubic-Bezier segments through the points (Catmull-Rom smoothing).

    Returns [(p1, c1, c2, p2), ...] with len(points) - 1 segments; each
    segment's endpoints are consecutive input points.
    """
    if len(points) < 2:
        return []
    ext = [points[0]] + list(points) + [points[-1]]
    segs = []
    for i in range(1, len(ext) - 2):
        p0, p1, p2, p3 = ext[i - 1], ext[i], ext[i + 1], ext[i + 2]
        c1 = (p1[0] + (p2[0] - p0[0]) / 6.0, p1[1] + (p2[1] - p0[1]) / 6.0)
        c2 = (p2[0] - (p3[0] - p1[0]) / 6.0, p2[1] - (p3[1] - p1[1]) / 6.0)
        segs.append((p1, c1, c2, p2))
    return segs
