# WhisperFlow-Local — Full Product Specification (source of truth)

A private, self-hosted Cantonese-English dictation app for macOS (Apple Silicon,
16GB RAM). This document is the single source
of truth. "Done" = every acceptance criterion below is implemented for real and demonstrated.

## 0. Principles (non-negotiable)
- **Private self-hosted inference.** The supported deployment uses local ASR.
  Default AI traffic uses a private server through an encrypted SSH tunnel.
  Users can configure their own private model endpoints. No telemetry or
  third-party cloud ASR/LLM.
- **Real inference.** Product code and end-to-end checks must never fabricate
  transcripts or LLM outputs. Unit tests may isolate dependencies with test
  doubles. The source check in J3 applies to `whisperflow_local/`.
- **Never freezes the UI.** All capture / ASR / LLM work runs off the AppKit main thread.
- **Graceful degradation.** Mic missing, remote LLM down, or model absent must degrade (e.g. raw ASR
  with a clear message), never crash.

## 1. Tech stack (pinned)
- Python 3.11+ with a **SwiftUI / AppKit** window and **Metal** renderer on
  macOS 14+. Global shortcuts and the menu-bar waveform stay available when
  the Studio window closes.
- Global hotkeys and shortcuts via **`pynput`**, literal Unicode typing via **Quartz**.
- Mic capture via **`sounddevice`** (16 kHz mono).
- **ASR = SenseVoiceSmall** via **`funasr`** `AutoModel("iic/SenseVoiceSmall")` + `fsmn-vad`,
  auto-language + inverse-text-normalization; emotion/event tags stripped from output.
  (Accepted equivalent if funasr install fails: `sherpa-onnx` SenseVoice int8.)
- **ASR backends** default to local SenseVoice. The optional private Qwen3-ASR
  endpoint uses the transcription `prompt` for contextual hints. A remote failure
  immediately falls back to local recognition. By default two consecutive
  failures pause remote requests for 30 seconds.
- **LLM** uses the configured private OpenAI-compatible chat endpoint. Keep
  thinking disabled. Choose sampling and output budgets by task, respecting
  `vllm_max_tokens` (default ceiling 4,096). An interrupted or truncated answer
  must take the failure path before any insertion.
- **LLM backend (as of 2026-11-09):** `llm_backend="remote"` sends every cleanup
  request to the selected vLLM endpoint (localhost by default). Remote failure propagates to the
  app's deterministic cleanup path; local Ollama is never contacted. Legacy
  backend classes remain only for compatibility with older configs/tests.
- Clipboard via **`pyperclip`**. History via **SQLite** (stdlib `sqlite3`).
- Config as JSON under `~/Library/Application Support/WhisperFlow-Local/`.

## 2. Features & acceptance criteria

### A. Capture & hotkeys
- A1 **Push-to-talk**: hold a global hotkey (default Right Option) to record; release to transcribe.
- A2 **Hands-free toggle**: a second hotkey starts/stops recording without holding.
- A2b **Generation hold**: `Shift` + the push-to-talk key records a *content-generation*
  request (C4). Match held bindings most specific first, excluding the trigger's
  own modifier family. Adding Shift during a hold upgrades it to generation.
  Releasing Shift first keeps that choice. Releasing the trigger ends the session
  exactly once, including recovery from a missed release. `pynput` exposes no
  `fn` key on macOS.
- A3 Hotkeys are **configurable** in Settings and persist across restarts.
- A4 Live **input-level / recording indicator** while capturing.
- AC: each mode records real audio and produces a real transcript inserted into the focused app.

### B. ASR engine
- B1 SenseVoiceSmall transcribes Cantonese, English, and **Cantonese-English code-switching** in
  one utterance without translating.
- B2 **VAD** handles multi-second / multi-sentence utterances.
- B3 **Language mode**: Auto / Cantonese / English / Mixed (selectable; Auto is default).
- B4 Model files download on first run with **visible progress**; cached afterwards (fully offline).
- B5 Use the resident local voice detector to suppress non-speech before
  ordinary remote transcription. Retry likely glossary echoes once without
  hints. Unavailable local detection must not disable remote recognition.
- AC: a real audio clip → real transcript printed (not asserted).

### C. AI formatting & generation (LLM layer, toggleable)
- C1 **Cleanup**: punctuation repair, filler-word and stutter removal, ASR homophone
  correction; code-switching kept verbatim.
- C2 **Two formatting modes** (as of 2026-09-03), picked in Studio and never
  overridden by anything else:
  - `Verbatim` (原文口語) — with output language set to follow speech, keeps the spoken wording. The model rewrites the whole
    utterance (an edit list cannot move a misplaced 。), but every rewrite must pass
    `textproc.guard_verbatim`: the output's characters minus punctuation and case must
    be a **subsequence** of the input's and keep ≥70% of them. That permits deleting
    fillers and rewriting marks while making translation, reordering, 書面語 conversion
    and summarising impossible. Homophone fixes travel as a separate edit list through
    `textproc.apply_edits`. Both channels come back from ONE model call.
  - `Structured` (書面結構化) — understands the utterance and re-emits it as structured
    written text in the spoken language: 口語→書面語, self-corrections resolved to the speaker's final
    intent, grouped and numbered. Deliberately unguarded; it is a transformation.
- C3 **Voice commands** parsed from speech and applied, not typed literally: new line, new
  paragraph, "scratch that"/"delete that" (drop last segment), "all caps", "send"/"press enter".
- C4 **Content generation** (hold `Shift`+push-to-talk) writes content from a
  spoken request. For an ambiguous request, a nonactivating **clarify panel**
  at the waveform pill asks up to two questions with 2–3 options and free text.
  Click, press 1–3 or type an answer. Esc and timeout skip remaining questions
  and generate with answers already given. The panel must close before insertion
  so the original app keeps focus.
- C5 **Output language**: a separate Studio control selects `auto` (follow speech, default),
  `en` (English), `zh-Hant` (Traditional Chinese), or `zh-Hans` (Simplified Chinese).
  This is independent of ASR language and interface language, persists in Config,
  and never changes a shared server's settings. Follow-speech retains the existing
  guarded Verbatim route and preserves English in Structured mode. A fixed language
  performs translation and the selected formatting style in one LLM call, including
  when AI Cleanup is off. The intentional translation does not use the subsequence
  guard. Explicit Chinese script selection takes precedence over `traditional_hk`.
  Generation uses the same selected language and does not ask for it again.
  Empty or token-truncated translations fail with a notice and no insertion;
  the original dictation remains available in History. Voice commands are parsed
  before translation; all-caps and send actions apply to the final result.
- AC: real private server output shown for both C2 modes, one C3 command, and both C4 paths
  (clear request → written directly; vague request → clarified, then written).

### D. Personalization
- D1 **Custom dictionary**: user word/replacement list (names, jargon, spellings) applied as
  post-processing and/or prompt hints; editable in Vocabulary.
- D2 **(removed 2026-09-03)** Per-app formatting rules. They silently overrode the mode the
  user had selected. The user's explicit formatting
  choice is authoritative. `Config.load` migrates old `app_rules` away.
- D3 All personalization persists in config.
- D4 Qwen hints support Smart, Extended and Off. Rank only declared terms
  locally. Keep phonetic post-processing specific to SenseVoice. Explicit
  dictionary rules work on both engines.
- D5 A user-initiated comparison submits the selected last recording twice at
  temperature zero with and without hints. Show raw results only. Refuse a
  changed recording and leave insertion, History and usage statistics untouched.
- AC: a dictionary replacement demonstrably changes output.

### E. Text injection
- E1 **Typing Effect** is on by default. Type literal Unicode into the focused
  app and paste newlines to avoid triggering Return. With the effect off, paste
  the full text via ⌘V. Restore previous clipboard text after automatic paste.
- E2 If typing stops partway, paste only the remaining text. If that fails,
  leave the remainder on the clipboard. A failed full paste can fall back to
  direct typing. Never repeat a prefix or auto-send an incomplete message.
- E3 **Copy Only** and missing Accessibility permission both leave the text on
  the clipboard for manual insertion.
- AC: injection path exercised (documented manual check for cross-app paste + automated clipboard test).

### F. History
- F1 Persist every transcription (timestamp, raw text, formatted text, app, profile, actual ASR engine) in SQLite.
- F2 View recent transcripts in Studio. Search History by app, original or result,
  copy or re-insert an entry, delete one entry or clear the library.
- F3 History and Vocabulary share range selection, multi-select, filtered
  select all, copy, confirmed delete and short-lived undo. A new search
  clears the previous selection. Select all includes unloaded matching pages.
- AC: after runs, DB contains real rows; re-insert works.

### G. Studio, settings, onboarding
- G1 Menu-bar **status icon** reflects state: idle / recording / transcribing / formatting / error.
- G2 **Studio** supports Dictate and Write, speech and output languages, and two
  dictation formats. Recordings started here open a result for review. External
  shortcut recordings target the original app and fall back to the clipboard if
  it loses focus. Settings covers hotkeys, ASR engine, AI cleanup, private model
  status, permissions, copy-only and launch-at-login. Vocabulary handles D1.
- G3 **Onboarding / first run**: guide the user to grant Microphone + Accessibility + Input
  Monitoring; show model-download progress.
- G4 **Feedback**: start/stop cue (sound or HUD) and a completion/error notification.
- G5 Appearance offers Prism, Ink and Tape with distinct recording controls,
  light/dark/system appearance and reduced motion. Respect system Reduce Motion.
- G6 Configure private ASR and LLM endpoints, manual or discovered model IDs,
  credentials and advanced options in Studio. Validate each draft before
  publishing it. Saving ASR settings does not implicitly enable remote ASR.
  Keep stored keys out of the UI. Never forward a key across a server change.
- AC: launch the native app, switch sections, record and inspect a result, and
  check the floating HUD, clarification panel, Dock and menu-bar controls.

### H. Robustness & privacy
- H1 UI never blocks (threaded pipeline).
- H2 If the LLM is unavailable, notify the user. Follow-speech dictation falls
  back to deterministic cleanup. Translation and generation insert nothing
  (see C4–C5). A missing ASR model gives an actionable error. Never call Ollama.
- H3 Model network calls use the selected private endpoints and first-run
  downloads. Discovery requests the catalogue without speech or transcripts.
  Do not follow redirects for credentialed requests or inference.
- AC: a disconnected server path shown degrading gracefully without an Ollama fallback.

### I. Packaging
- I1 One-command run after `pip install -r requirements.txt` (documented entrypoint).
- I2 **Launch-at-login** option.
- I3 (Nice-to-have) `.app` bundle via py2app/pyinstaller with a build script.
- AC: entrypoint runs; launch-at-login toggles a real LaunchAgent/login item.

### J. Testing & verification
- J1 Real **end-to-end** script: real audio → real SenseVoiceSmall transcript →
  real configured private model cleanup → printed output.
- J2 Automated tests for: voice-command parsing (C3), dictionary replacement (D1), the
  Verbatim rewrite guard (C2 — accepts filler/punctuation edits, rejects translation,
  reordering, insertion and summarising), clarify parsing + the worker/main handoff (C4),
  hold-binding exclusivity (A2b), history storage (F1), tag-stripping (B1). All pass.
- J3 Run `git grep --untracked -inE 'mock|fake|dummy|stub|placeholder|hardcode|lorem|TODO' -- whisperflow_local/`
  and show that the product source is clean.
- J4 A **self-audit checklist** mapping every criterion A1…I3 to its implementing module + test,
  printed at the end.

## 3. Non-goals
- Cloud ASR/LLM, accounts, sync, mobile. Native-streaming ASR (chunked/VAD is acceptable).
  A perfectly signed/notarized distributable (unsigned local build is fine).

## 4. Definition of done
Every acceptance criterion in §2 is implemented for real and its evidence is surfaced in the
conversation (test output, real e2e stdout, clean grep, launch log, and the §J4 self-audit table).
