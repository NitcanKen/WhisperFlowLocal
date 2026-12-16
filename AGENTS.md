# WhisperFlow-Local

Private Cantonese–English dictation and content generation for macOS on Apple
Silicon. Use [SPEC.md](SPEC.md) for the affected acceptance criteria and
[README.md](README.md) for setup and manual checks. The dated designs under
`docs/superpowers/specs/` describe earlier versions.

## Working in this checkout

- Check the working diff before editing. Preserve unrelated local changes.
- In `whisperflow_local/`, start with `app.py` for the live pipeline.
  `_process_audio` handles dictation and `_process_generation` handles spoken
  requests. Check `_build_asr_router` and `_build_router` for the active backends.
- For UI work, `native/Host.swift` owns windows and the menu bar. `Studio.swift`
  holds SwiftUI state. `whisperflow_local/studio.py` bridges public fields and
  events on the main thread. Never pass the entire config to the view layer.
- Define settings in `config.DEFAULTS`, migrate in `Config.load()` and persist
  via `Config.set()` or `Config.update()` for grouped changes. Keep server
  details in the on-demand editor contract in `model_settings.py`. Credentials
  are write-only in Studio. Pair English and zh-HK in Swift's `Studio.t` and Python's
  `i18n.py` for pipeline notices.
- The launcher built by `scripts/make_app.sh` runs the live checkout. Relaunch
  after Python or Swift edits. `scripts/build_ui.sh` rebuilds the UI automatically.
  Rebuild the launcher only for bundle changes or a moved checkout.
  Rebuilding can reset macOS permissions.

## Behavior to preserve

- Default ASR is local SenseVoice. Remote Qwen ASR is opt-in. The LLM uses
  private vLLM over SSH with `enable_thinking=false` and no Ollama
  fallback. Keep secrets and private speech data out of commits and reports.
- Respect Studio's Verbatim or Structured choice. For follow-speech Verbatim,
  keep Cantonese and English in order. Run the rewrite through
  `textproc.guard_verbatim` (subsequence, ≥70% retained) before `apply_edits`.
  Structured and explicit translation bypass that guard.
- Output language is independent of ASR and UI language. Fixed-language
  dictation requires translation even with AI Cleanup off. Explicit script
  choices override `traditional_hk`.
- On LLM failure, follow-speech dictation uses deterministic cleanup with a
  notice. Failed translation or generation must insert nothing. Keep the
  original dictation in History if translation fails.
- Keep capture and inference off the AppKit main thread and the keyboard
  event tap. In `hotkeys.py`, use `context_mods` to match the most specific
  hold first. Shift can upgrade an active hold. End it exactly once even if
  the release event is missed or late.
- Only the worker waits for clarification. Esc or timeout generates with the
  answers so far. Finish hiding the nonactivating panel before resolving the
  request so text goes to the original app.
- Show Studio recordings for review. Check the foreground PID before external
  insertion and auto-send. In `injector.py`, paste newlines without Return. After partial
  typing, retry only the remaining text. Never auto-send on clipboard fallback.

## Verification

- Use the repo's Python 3.11 virtualenv. A focused check for Verbatim is
  `.venv/bin/python -m pytest -q tests/test_verbatim_guard.py`. Add regression
  coverage for changed behavior, including the relevant failure path.
- Run `scripts/check.sh` for code changes. It runs pytest and the SwiftUI
  `--selftest` with a temporary home. Fix regressions and rerun affected checks.
  For docs alone, verify links, commands and `git diff --check`.
- Run `.venv/bin/python scripts/itest_studio.py` for native interaction changes.
  Inspect all three themes at idle, recording and processing, including a
  compact window. Check reduced motion, list shortcuts and model draft errors.
- Use test doubles only in unit tests. For real inference, run
  `.venv/bin/python scripts/e2e.py` with the configured private tunnel. It uses
  synthesized audio and real models. Verify physical hotkeys, focus and text
  insertion separately in a disposable text document when those paths change.
- Report what passed and which live checks remain unverified. Keep the full
  SPEC §J audit for whole-product acceptance.
