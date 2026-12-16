# WhisperFlow Local

**Cantonese and English dictation for Apple Silicon Macs.** Hold Right Option,
say 「聽日開會，個 project deadline 係 Friday」 and release to type at the
cursor. Open Studio when you want to review a draft before inserting it.

![WhisperFlow Studio in Prism with Cantonese and English sample entries](docs/images/prism.jpg)

**[Install](#install) · [First recording](#first-recording) · [Models and privacy](#models-and-privacy) · [Shortcuts](#shortcuts) · [Development](#development)**

## Choose how to write

| Mode | What happens |
| --- | --- |
| Verbatim · 原文口語 | Keeps spoken wording and language switches. Optional cleanup handles punctuation, fillers and recognition errors. |
| Structured · 書面結構化 | Uses the language model to turn a spoken draft into organized writing. |
| Write · 生成 | Takes a spoken brief and writes a new draft. Answer up to two questions or press Esc to continue with the answers so far. |

**Speech** controls recognition. **Output** controls the written language.
Choose **Same as speech** to keep mixed Cantonese and English, or select
English, Traditional Chinese or Simplified Chinese for translation. Change
the interface language separately in Settings → General.

## Install

Use macOS 14 or later on Apple Silicon, Python 3.11 and Xcode 26 or Command
Line Tools with the macOS 26 SDK. From the repository root, run

```sh
python3.11 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
scripts/make_app.sh
open ~/Applications/WhisperFlow-Local.app
```

The launcher uses this checkout and virtual environment. Keep both in place.
SenseVoiceSmall downloads on first use and is cached locally. Allow about
1 GB for the speech model in addition to the Python dependencies.

## First recording

1. Open **Settings → Access**. Grant Microphone for recording, Input Monitoring
   for global shortcuts and Accessibility for direct insertion. Reopen the app
   after changing macOS permissions.
2. For a local first run, choose **SenseVoice**, turn **AI cleanup** off in
   **Settings → Models** and use **Verbatim** with **Same as speech**.
3. In Studio, click the microphone, speak a sentence and click again.
   Compare the original and result, then copy the text or insert it into
   the previous app.
4. Try holding **Right Option** in a blank TextEdit document. A shortcut
   recording goes directly to the original app. If focus changes, WhisperFlow
   copies the result to the clipboard.

Closing the window leaves dictation available. Use the menu-bar waveform or
Dock icon to reopen Studio.

## Make Studio yours

Click the palette beside Settings to switch themes. **Prism** uses a Metal
orb and waveform. **Ink** places the microphone in a sun above water that
responds to speech. **Tape** pairs a physical record button with spinning
reels and a segmented level meter.

| Ink · 紙墨 | Tape · 盤帶 |
| --- | --- |
| ![Ink landscape and sun microphone](docs/images/ink.jpg) | ![Tape deck during recording](docs/images/tape.jpg) |

All three support light, dark and system appearance. Reduce Motion keeps
the level and timer visible. Screenshots use sample entries.

In **General**, choose clipboard-only delivery, paste in one step or adjust
the typing effect from 1 to 500 characters per second. In **Vocabulary**,
leave the replacement blank for a recognition hint or add a correction such
as `whisper flow → WhisperFlow`.

## Shortcuts

| Action | Default |
| --- | --- |
| Dictate | Hold Right Option |
| Write from a spoken brief | Hold Shift + Right Option |
| Start or finish hands-free recording | ⌘⇧D |
| Studio, History, Vocabulary, Settings | ⌘1 through ⌘4 |
| Settings | ⌘, |
| Hide window or quit | ⌘W or ⌘Q |

Rebind recording controls in **Settings → Shortcuts**. You can disable Write
and hands-free shortcuts independently.

In History or Vocabulary, choose **Select** or ⌘-click rows. ⇧-click selects
a range. Outside text fields, ⌘A selects all matching results across pages,
⌘C copies them in display order and Delete asks for confirmation. Change the
search to clear the selection. Use **Undo** or ⌘Z while the deletion notice
is visible. **Clear History** permanently clears the entire library.

## Using vocabulary with Qwen3-ASR

**Vocabulary → Qwen hints** controls the terms sent with audio. Both bare
terms and the target side of a replacement can guide recognition. A compatible
speech server receives a comma-separated `prompt`. It may choose another
spelling when the audio supports it. SenseVoice uses local phonetic correction
after transcription. An explicit replacement rule applies to either engine.

- **Smart** selects up to 24 terms within 640 characters. For larger lists
  it prioritizes new entries and terms used recently in the destination app.
  Ranking runs locally over the last 40 results. Only saved terms can enter
  the prompt.
- **Extended** allows up to 100 terms within 2,048 characters. Longer prompts
  can bias unrelated words. Use Compare to check a problematic phrase.
- **Off** disables Qwen speech hints. Dictionary rules, spelling preferences
  and language model cleanup remain independent.

**Compare** shows the time of the last recording. Confirming sends the same
audio to the selected speech server twice at temperature zero, first without
hints and then with them. Expand the result to see which terms were sent.
The comparison shows raw ASR output, bypassing normal speech detection,
automatic retries, cleanup, insertion and History. No audio is sent by opening
the panel. An unchanged result for one phrase is inconclusive.

## Models and privacy

**Speech recognition is local by default. AI cleanup is enabled by default**
and sends text to the configured private language model. For local dictation
after model download, use the settings in [First recording](#first-recording).

| Feature | Where data goes |
| --- | --- |
| SenseVoice | Audio stays on the Mac. |
| Optional Qwen3-ASR | The selected server receives audio and enabled hints. Local SenseVoice is the fallback. |
| AI cleanup, translation and Write | The private vLLM server receives text and relevant vocabulary. Translation and Write use it even when cleanup is off. |
| Find models | Requests the server catalogue with the configured credential. No recording or transcript is included. |

Open **Settings → Models → Configure** for the relevant service. Enter a
trusted base URL including `/v1`, an API key if needed and the model ID.
Choose **Find models** to browse available IDs or enter one manually while
offline. Advanced controls cover timeouts, output limits and ASR fallback.
Save applies changes to the next recording. Remote speech recognition
requires explicitly selecting Qwen3-ASR.

For normal Qwen recordings, the resident local voice detector skips non-speech
before upload. A suspected glossary echo gets one retry without hints.
A remote error sends that recording to SenseVoice immediately. By default
two consecutive failures pause remote attempts for 30 seconds.

**Language model → Configure → Advanced** offers Auto, Fast, Balanced,
Quality and Custom. Auto adapts the sampling and output budget to the task.
The three fixed presets budget 1,024, 2,048 or 4,096 tokens for Write.
Long dictations can request more space, within the configured ceiling.
Custom exposes temperature and Top P. Set Top K to zero to omit it.
Verbatim cleanup and clarification planning always use temperature zero.

**Settings → Models → Processing times** shows median and 95th percentile
times for the last 100 runs in memory, with local fallbacks and error counts.
Only runs that used a stage count toward its percentiles. Total time excludes
waiting for clarification. History details identify the recognizer used for
new entries. Older records have no engine label.

The default language endpoint is `http://127.0.0.1:18804/v1`. Supply your
own compatible service or follow the [SSH tunnel guide](docs/private-inference.md).
Use HTTPS or a trusted encrypted tunnel. If AI is unreachable, same-language
dictation falls back to local cleanup. Failed translation or generation
inserts nothing. A failed translation leaves the original in History.

### Local storage

WhisperFlow stores data under `~/Library/Application Support/WhisperFlow-Local/`.

- `config.json` contains preferences and any saved API keys in plain text
  with owner-only permissions (`0600`). The editor never displays a saved key.
  Launch-time `WHISPERFLOW_VLLM_API_KEY` and `WHISPERFLOW_QWEN_ASR_API_KEY`
  take precedence and lock the corresponding key and server controls.
- `history.sqlite3` holds transcripts and results. Clearing History leaves
  `app.log` and `last_recording.wav` intact. New recordings use owner-only
  permissions. New ASR logs record character counts. Older logs may contain speech.
  Keep these files out of issue reports and commits.

## Development

Relaunch after editing Python or Swift. The launcher rebuilds the native UI
when needed. Rebuild the launcher only after moving the checkout or changing
the bundle, since macOS may reset its permissions.

```sh
scripts/check.sh                         # Python tests and SwiftUI bridge self-test
.venv/bin/python scripts/itest_studio.py # Native desktop interactions in a temporary home
.venv/bin/python scripts/e2e.py          # Synthesized speech and real inference
```

The last command requires a working private language server and sends test
text to it. Verify physical shortcuts and insertion separately in a disposable
document. See the [product specification](SPEC.md) and [repository guide](AGENTS.md).
