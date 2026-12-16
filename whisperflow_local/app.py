"""WhisperFlow's native studio, global shortcuts and private inference pipeline."""
import fcntl
import os
import queue
import subprocess
import threading
import time

from AppKit import NSApplication, NSAutoreleasePool

from . import APP_NAME, launchagent, paths, permissions
from .applog import log
from .asr import ASRUnavailable, RemoteQwenASRBackend, SenseVoiceEngine
from .asr_router import ASRRouter
from .audio import Recorder, duration_seconds, save_wav
from .clarify import CLARIFY_TIMEOUT, ClarifyRequest
from .config import Config, DEFAULTS
from .frontmost import frontmost_app_name, frontmost_pid
from .history import History
from .inference import SMART_LIMIT, Timings, looks_like_glossary, speech_hints
from .hotkeys import HotkeyManager, retarget_hold, validate_shortcuts
from .i18n import set_language, tr
from .injector import copy_to_clipboard, delete_chars, insert, press_enter
from .keycap import pretty_combo, pretty_key
from .llm import LLMUnavailable, VLLMBackend
from .model_settings import (
    SettingError, discover_models, editor_snapshot, probe_options, validated_settings,
)
from .router import LLMRouter
from .sounds import play
from .studio import CHOICES, SWITCHES, NativeStudio, change_words, edit_word, preference_snapshot
from .textproc import (
    apply_dictionary, apply_edits, apply_phonetic_hotwords, guard_verbatim,
    parse_voice_commands, quick_clean, requested_script, should_use_llm,
    to_simplified, strip_punctuation, to_hk, vocab_terms,
)


class WhisperFlowApp:
    def __init__(self, *, testing=False):
        paths.ensure_dirs()
        if not testing:
            self._acquire_single_instance_lock()
        self.config = Config()
        set_language(self.config.get("ui_language"))
        self.recorder = Recorder()
        self.timings = Timings()
        self._compare_lock = threading.Lock()
        self._session_app = ""
        self.asr = self._build_asr_router()
        self.history = History()
        self.llm = self._build_router()
        self.state = "loading"
        self.state_msg = tr("status_loading_model")
        self._last_inserted = self._last_insert_path = ""
        self._last_target = self._target_pid = None
        self._local_session = False
        self._session_mode = "dictate"
        self._asr_fallback = False
        self._capture_session = None
        self._capture_deadline = 0.0
        self._capture_kind = None
        self._clarify_req = self._clarify_pending = None
        self._question_serial = 0
        self._search = ""
        self._limit = 60
        self._library_revision = 0
        self._last_removal = None
        self._removal_id = 0
        self._clear_epoch = 0
        self._restore_lock = threading.Lock()
        self._last_activity = None
        self._controls = queue.SimpleQueue()
        self._jobs = queue.SimpleQueue()
        self._updates = queue.SimpleQueue()
        self._library_requests = queue.SimpleQueue()
        self.hotkeys = HotkeyManager(
            self.config.get("ptt_key"), self.config.get("toggle_hotkey"),
            self.config.get("generate_hotkey"),
            on_ptt_down=lambda mode: self._control("start", mode),
            on_ptt_up=lambda mode: self._control("stop", mode),
            on_toggle=lambda: self._control("toggle"),
            on_ptt_mode=lambda mode: self._control("upgrade", mode),
        )
        self.ui = NativeStudio(self.config, self._refresh_ui, testing=testing)
        if testing:
            self.ui.send("library", self._library_snapshot("", self._limit))
            self._refresh_ui()
            return
        for target in (self._control_loop, self._work_loop, self._library_loop):
            threading.Thread(target=target, daemon=True).start()
        self._refresh_history()
        if os.environ.get("WFL_NO_PRELOAD"):
            self.state, self.state_msg = "idle", tr("status_ready")
        else:
            threading.Thread(target=self._preload, daemon=True).start()
        self.hotkeys.start()

    def _acquire_single_instance_lock(self):
        self._lockfile = open(os.path.join(paths.APP_SUPPORT, "app.lock"), "w")
        try:
            fcntl.flock(self._lockfile, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            print(f"{APP_NAME} is already running — exiting this copy.")
            raise SystemExit(0)

    def _notify(self, title, message):
        self._updates.put(("toast", {"text": f"{title} — {message}", "icon": "exclamationmark.circle.fill"}))

    def _toast(self, message):
        self.ui.send("toast", {"text": message})

    def _preferences(self):
        self.ui.send("prefs", preference_snapshot(self.config))

    def _library_snapshot(self, query, limit):
        rows = self.history.recent(limit + 1, query)
        return {"matching": self.history.matching_ids(query), "query": query,
                "rows": rows[:limit], "more": len(rows) > limit,
                "latest": self.history.recent(3) if query else rows[:3],
                "count": self.history.count()}

    def _refresh_history(self):
        self._library_revision += 1
        self._library_requests.put((self._library_revision, self._search, self._limit))

    def _library_loop(self):
        while True:
            request = self._library_requests.get()
            try:
                if isinstance(request[0], str):
                    self._history_action(*request)
                    continue
                revision, query, limit = request
                if revision != self._library_revision:
                    continue
                snapshot = self._library_snapshot(query, limit)
                self._updates.put(("library", (revision, snapshot)))
            except Exception as exc:
                self._notify(tr("menu_history"), str(exc))

    def _history_action(self, action, items, epoch):
        """Mutations run in order even if a search supersedes a pending refresh."""
        if action == "restore":
            with self._restore_lock:
                if epoch != self._clear_epoch:
                    return
                self.history.restore(items)
            self._updates.put(("dirty", None))
        elif action == "copyMany":
            rows = self.history.selected(items)
            if rows:
                self._updates.put(("clipboard", "\n\n".join(row["formatted"] for row in rows)))
        elif action == "deleteMany":
            rows = self.history.selected(items, remove=True)
            if rows:
                self._updates.put(("removed", (epoch, rows)))

    def _refresh_ui(self):
        # UI callbacks enqueue actions. Drain on a later main-loop tick, never
        # publish into an active SwiftUI view update or while a key is matched.
        while not self.ui.events.empty():
            evt = self.ui.events.get()
            try:
                self._handle(evt)
            except Exception as exc:
                self._notify(tr("notify_pipeline_err"), str(exc))
                self._preferences()
        if self._last_removal and time.monotonic() > self._last_removal[0]:
            self._last_removal = None
        self._poll_capture()
        self._poll_clarify()
        activity = (self.state, self._session_mode, self.state_msg, self._local_session,
                    self._asr_fallback, self._capture_kind or "")
        if activity != self._last_activity:
            self._last_activity = activity
            self.ui.send("activity", dict(zip(
                ("state", "mode", "message", "local", "fallback", "capture"), activity)))
        if self.state == "recording":
            self.ui.level(self.recorder.level)
        while not self._updates.empty():
            kind, value = self._updates.get()
            if kind == "dirty":
                self._refresh_history()
            elif kind == "removed":
                epoch, rows = value
                if epoch == self._clear_epoch:
                    self._offer_undo("history", rows, len(rows))
                self._refresh_history()
            elif kind == "library":
                revision, snapshot = value
                if revision == self._library_revision:
                    self.ui.send("library", snapshot)
            elif kind == "clarify":
                if not value.done.is_set():
                    self._clarify_req = value
                    self._show_clarify(value)
            elif kind == "prefs":
                self._preferences()
            elif kind == "checked":
                router, status = value
                if router is self.llm:
                    self.ui.send("connection", status)
            else:
                self.ui.send(kind, value)

    def _handle(self, event):
        action = event["action"]
        key, value = event.get("key"), event.get("value")
        if action == "record":
            if event.get("mode") in ("generate", "dictate"):
                self._control("studio", event["mode"])
        elif action in ("toggle", "stop", "discard"):
            self._control(action)
        elif action == "set":
            if key == "login" and type(value) is bool:
                if launchagent.is_enabled() != value:
                    threading.Thread(target=self._login, daemon=True).start()
            elif key == "typing_cps" and type(value) in (float, int) and 1 <= value <= 500:
                self.config.set(key, value)
                self._preferences()
            elif ((key in CHOICES and value in CHOICES[key])
                  or (key in SWITCHES and type(value) is bool)):
                if key == "asr_engine" and self.state not in ("idle", "error"):
                    return
                self.config.set(key, value)
                if key == "ui_language":
                    set_language(value)
                elif key == "asr_engine":
                    self.asr.set_engine(value)
                    self._asr_fallback = False
                    self.state = "loading"
                    self.state_msg = tr("status_loading_model")
                    threading.Thread(target=self._preload, daemon=True).start()
                self._preferences()
        elif action == "refresh":
            self._preferences()
        elif action in ("word", "removeWord"):
            changed = edit_word(self.config, event["source"], event["replacement"],
                                remove=action == "removeWord")
            if changed and self._last_removal and self._last_removal[1] == "words":
                self._last_removal = None
            self._preferences()
            self._toast(tr("studio_vocab_saved" if changed else "studio_vocab_same"))
        elif action in ("removeWords", "editWord"):
            previous = {k: self.config.get(k) for k in ("dictionary", "hotwords")}
            count = change_words(self.config, event["words"],
                                 new=event["new"] if action == "editWord" else None)
            self._preferences()
            if not count:
                self._toast(tr("studio_word_conflict"))
            elif action == "removeWords":
                self._offer_undo("words", previous, count)
            else:
                self._last_removal = None
                self._toast(tr("studio_vocab_saved"))
        elif action == "search":
            self._search, self._limit = value, 60
            self._refresh_history()
        elif action == "more":
            self._limit += 60
            self._refresh_history()
        elif action in ("deleteMany", "copyMany"):
            if isinstance(event.get("ids"), list) and event["ids"]:
                self._library_requests.put((action, event["ids"], self._clear_epoch))
        elif action == "undoRemoval":
            if self._last_removal and event.get("id") == self._removal_id:
                deadline, scope, previous = self._last_removal
                self._last_removal = None
                if deadline >= time.monotonic():
                    if scope == "words":
                        self.config.update(previous)
                        self._preferences()
                    else:
                        self._library_requests.put(("restore", previous, self._clear_epoch))
        elif action in ("delete", "clear"):
            if action == "delete":
                self.history.delete(int(event["id"]))
            else:
                with self._restore_lock:
                    self._clear_epoch += 1
                    self._last_removal = None
                    self.history.clear()
            self._refresh_history()
        elif action == "insert":
            self._jobs.put(("insert", (event["text"], int(event["pid"]))))
        elif action == "capture" and key in ("ptt", "toggle", "generate") and self.state in ("idle", "error"):
            self._capture_session = self.hotkeys.begin_capture(key)
            self._capture_kind = key
            self._capture_deadline = time.monotonic() + 10
        elif action in ("resetKeys", "disableKey") and self.state in ("idle", "error"):
            self._cancel_capture()
            if action == "resetKeys":
                self._save_shortcuts({k: DEFAULTS[k] for k in ("ptt_key", "toggle_hotkey", "generate_hotkey")})
            elif key in ("toggle", "generate"):
                self._save_shortcuts({key + "_hotkey": ""})
        elif action == "cancelCapture":
            self._cancel_capture()
        elif action == "answer" and event["serial"] == self._question_serial:
            self._answer(event["choice"])
        elif action == "closed":
            self._resolve_clarify()
        elif action == "access":
            pane = {"mic": "Privacy_Microphone", "keys": "Privacy_ListenEvent",
                    "access": "Privacy_Accessibility"}[key]
            if key == "access":
                permissions.prompt_accessibility()
            if key == "keys":
                permissions.request_input_monitoring()
            subprocess.Popen(["open", f"x-apple.systempreferences:com.apple.preference.security?{pane}"])
        elif action == "hintInfo":
            self.ui.send("hintInfo", self._hint_info())
        elif action == "compareHints":
            self._start_comparison(event)
        elif action == "checkConnection":
            options = probe_options(self.config, "llm", {})
            threading.Thread(target=self._check_connection, args=(self.llm, options), daemon=True).start()
        elif action == "editModel" and key in ("llm", "asr"):
            self.ui.send("modelDraft", editor_snapshot(self.config, key))
        elif action in ("probeModel", "saveModel") and key in ("llm", "asr"):
            self._model_edit(event)

    def _speech_hints(self, app):
        mode = self.config.get("speech_hints")
        # Keep newly added bare hints at the end, even with many dictionary rules.
        terms = vocab_terms(self.config.get("dictionary"), []) + list(self.config.get("hotwords") or [])
        recent = self.history.recent(40) if mode == "smart" and len(terms) > SMART_LIMIT else ()
        return speech_hints(terms, mode, recent=recent, app=app)

    @staticmethod
    def _audio_id(stat):
        return f"{stat.st_ino}-{stat.st_size}-{stat.st_mtime_ns}"

    def _hint_info(self):
        try:
            stat = os.stat(paths.AUDIO_TMP)
        except OSError:
            return {"sample": "", "recorded": 0}
        return {"sample": self._audio_id(stat), "recorded": stat.st_mtime}

    def _start_comparison(self, event):
        # Snapshot the destination before leaving the main thread. Never let
        # a trial trigger local fallback, text delivery or a history entry.
        reply = {"id": event["id"], "status": "busy"}
        if self.asr.backend == "local" or self.state not in ("idle", "error") or not self._compare_lock.acquire(False):
            self.ui.send("hintResult", reply)
            return
        try:
            backend = RemoteQwenASRBackend.from_config(self.config)
            args = (reply, event["sample"], backend, self.config.get("language"), self._session_app)
            threading.Thread(target=self._compare_hints, args=args, daemon=True).start()
        except Exception:
            self._compare_lock.release()
            self.ui.send("hintResult", reply)

    def _compare_hints(self, reply, sample, backend, language, app):
        try:
            reply["status"] = "changed"
            with open(paths.AUDIO_TMP, "rb") as f:
                # Check both sides of the read. A new recording may have
                # replaced the one the user explicitly chose to compare.
                if self._audio_id(os.fstat(f.fileno())) != sample:
                    return
                audio = f.read()
                if self._audio_id(os.fstat(f.fileno())) != sample:
                    return
            hints = self._speech_hints(app)
            if not hints:
                reply["status"] = "empty"
                return
            backend.temperature = 0
            before = backend.transcribe_bytes(audio, language)
            after = backend.transcribe_bytes(audio, language, hints)
            reply.update(status="ok", before=before, after=after, terms=hints)
        except ASRUnavailable:
            reply["status"] = "offline"
        except OSError:
            reply["status"] = "changed"
        finally:
            self._compare_lock.release()
            self._updates.put(("hintResult", reply))

    def _offer_undo(self, scope, old, count):
        self._removal_id += 1
        self._last_removal = (time.monotonic() + 10, scope, old)
        self.ui.send("removal", {"id": self._removal_id, "count": count})

    def _model_edit(self, event):
        kind = event["key"]
        reply = {"id": event["id"], "models": []}
        probe = event["action"] == "probeModel"
        try:
            changes = validated_settings(self.config, kind, event["fields"], probe=probe)
            if probe:
                args = probe_options(self.config, kind, changes)
                threading.Thread(target=self._probe_model, args=(args, reply), daemon=True).start()
                return
            if self.state not in ("idle", "error"):
                raise SettingError("busy")
            self.config.update(changes)
            if kind == "llm":
                self.llm = self._build_router()
                self.ui.send("connection", "unknown")
            else:
                self.asr = self._build_asr_router(local=self.asr.local)
                self._asr_fallback = False
            self._preferences()
            reply["status"] = "saved"
        except SettingError as exc:
            reply["status"] = str(exc)
        except OSError:
            reply["status"] = "storage"
        self.ui.send("modelReply", reply)

    def _probe_model(self, options, reply):
        status, models = discover_models(*options)
        self._updates.put(("modelReply", dict(reply, status=status, models=models)))

    def _check_connection(self, router, options):
        status, _ = discover_models(*options)
        if status not in ("online", "missing", "unauthorized", "catalog"):
            status = "offline"
        self._updates.put(("checked", (router, status)))

    def _model_status(self, error=None):
        if error is None:
            self._updates.put(("connection", "online"))
            return
        self.timings.current["failed"] = True
        if "token limit" in str(error):
            return tr("studio_too_long")
        self._updates.put(("connection", "offline"))
        return tr("studio_no_ai")

    def _login(self):
        try:
            launchagent.toggle()
        except Exception as exc:
            self._notify(tr("menu_login"), str(exc))
        finally:
            self._updates.put(("prefs", None))

    def _control(self, action, mode="dictate"):
        self._controls.put((action, mode))

    def _control_loop(self):
        while True:
            action, mode = self._controls.get()
            pool = NSAutoreleasePool.alloc().init()
            try:
                if action == "upgrade" and self.state == "recording":
                    self._recording_mode_changed(mode)
                elif action == "discard" and self.state == "recording":
                    self.recorder.stop()
                    self.state, self.state_msg = "idle", tr("status_ready")
                elif action == "stop" or (action == "toggle" and self.state == "recording"):
                    self._end_recording(self._session_mode)
                elif action in ("start", "studio", "toggle") and self.state in ("idle", "error"):
                    pid = frontmost_pid()
                    self._target_pid = pid
                    self._local_session = action == "studio" or pid == os.getpid()
                    self._session_app = "WhisperFlow" if self._local_session else frontmost_app_name()
                    self._begin_recording(mode)
            except Exception as exc:
                self.state, self.state_msg = "error", str(exc)
            finally:
                del pool

    def _begin_recording(self, mode: str = "dictate"):
        if self.state in ("recording", "clarifying"):
            return
        try:
            self.recorder.start()
            self._session_mode = mode
            self.state = "recording"
            self.state_msg = tr("status_recording_gen" if mode == "generate"
                                else "status_recording")
            play("start", self.config.get("sounds"))
        except Exception as exc:
            self.state = "error"
            log("audio", f"capture failed: {exc}")
            play("error", self.config.get("sounds"))
            self.state_msg = tr("notify_mic_body")

    def _end_recording(self, mode: str = "dictate"):
        if self.state != "recording":
            return
        audio = self.recorder.stop()
        play("stop", self.config.get("sounds"))
        if duration_seconds(audio) < 0.3:
            self.state = "idle"
            self.state_msg = tr("status_too_short")
            self._updates.put(("toast", {"text": self.state_msg, "icon": "waveform"}))
            return
        self.state = "transcribing"
        self.state_msg = tr("status_transcribing")
        # Generation is a different pipeline (ASR -> LLM writes the text ->
        # paste); it must not re-enter the formatting-profile logic.
        self._jobs.put(("generate" if mode == "generate" else "transcribe", audio))

    def _recording_mode_changed(self, mode: str):
        """A modifier arrived after the hold started (people press the
        push-to-talk key first and add Shift a moment later). Reflect the
        upgrade so the user can see generation is armed mid-utterance."""
        if self.state != "recording":
            return
        self._session_mode = mode
        self.state_msg = tr("status_recording_gen" if mode == "generate"
                            else "status_recording")

    def _preload(self):
        try:
            self.asr.ensure_loaded(
                progress_cb=lambda _: setattr(self, "state_msg", tr("status_loading_model")))
            self.state = "idle"
            self.state_msg = tr("status_ready")
            log("model", f"{self.asr.engine_name} loaded; app ready")
        except Exception as exc:
            self.state = "error"
            self.state_msg = f"{tr('notify_model_fail')}: {exc}"
            log("model", f"load FAILED: {exc}")

    def _work_loop(self):
        while True:
            kind, payload = self._jobs.get()
            if kind != "insert":
                self.timings.begin()
            pool = NSAutoreleasePool.alloc().init()
            try:
                if kind == "insert":
                    self._reinsert(*payload)
                elif kind == "transcribe":
                    self._process_audio(payload)
                elif kind == "generate":
                    self._process_generation(payload)
            except Exception as exc:
                self.state = "error"
                self.state_msg = f"{tr('notify_pipeline_err')}: {exc}"
                play("error", self.config.get("sounds"))
            finally:
                if kind != "insert":
                    self._updates.put(("performance", self.timings.finish(self.state == "error")))
                del pool

    def _transcribe(self, audio):
        with self.timings.measure("asr"):
            wav = save_wav(audio, paths.AUDIO_TMP)
            log("audio", f"{duration_seconds(audio):.1f}s captured")
            remote = self.asr.backend == "auto"
            if remote and not self.asr.local.has_speech(audio):
                log("vad", "no speech detected")
                return ""
            hints = self._speech_hints(self._session_app) if remote else []
            language = self.config.get("language")
            raw = self.asr.transcribe(wav, language, context=hints)
            if self.asr.engine_name == "qwen3" and looks_like_glossary(raw, hints):
                log("asr", "possible glossary echo, retrying without hints")
                raw = self.asr.transcribe(wav, language)
            self._asr_fallback = self.asr.backend == "auto" and self.asr.engine_name == "sensevoice"
            self.timings.current["fallback"] = self._asr_fallback
            log("asr", f"({self.asr.engine_name}) chars={len(raw)}")
            return raw

    def _clean_base(self, text, vocab, hk):
        cleaned = quick_clean(text, vocab=vocab, hk=hk)
        # Remote Qwen has already heard the glossary at decode time. Do not
        # second-guess its output with blanket fuzzy replacements.
        if self.asr.engine_name == "sensevoice":
            return apply_phonetic_hotwords(cleaned, vocab)
        return cleaned

    def _process_audio(self, audio):
        output_language = self.config.get("output_language")
        raw = self._transcribe(audio)
        if not raw.strip():
            self.state = "idle"
            self.state_msg = tr("status_heard_nothing")
            self._updates.put(("toast", {"text": self.state_msg, "icon": "waveform"}))
            return

        text = apply_dictionary(raw, self.config.get("dictionary"))
        parsed = parse_voice_commands(text)

        if parsed.scratch:
            if (not self._local_session and self._last_inserted
                    and self._last_insert_path in ("paste", "type")
                    and self._last_target == self._target_pid == frontmost_pid()):
                delete_chars(len(self._last_inserted))
                self.state_msg = tr("status_scratched")
            else:
                self.state_msg = tr("status_nothing_to_scratch")
            self._last_inserted = ""
            self.state = "idle"
            return

        app_name = self._session_app
        profile = self.config.get("profile")

        formatted = parsed.text
        hk = self.config.get("traditional_hk")
        if output_language != "auto" and parsed.text:
            self.state = "formatting"
            self.state_msg = tr("status_translating",
                                language=tr(f"output_language_{output_language}"))
            vocab = self._vocab_list()
            base = self._clean_base(parsed.text, vocab, False)
            try:
                with self.timings.measure("ai"):
                    formatted = self.llm.translate(base, output_language,
                                                    profile=profile, vocab=vocab)
                self._model_status()
                log("route", f"translation ({output_language}, {self.llm.model})")
            except LLMUnavailable as exc:
                self.history.add(raw, parsed.text, app_name,
                                 f"{profile} (translation failed)", self.asr.engine_name)
                self._updates.put(("dirty", None))
                self.state = "error"
                self.state_msg = tr("status_translation_failed")
                log("route", f"translation failed — {exc}")
                play("error", self.config.get("sounds"))
                self._model_status(exc)
                return
        elif should_use_llm(self.config.get("llm_enabled"), parsed.text):
            self.state = "formatting"
            self.state_msg = f"{tr('status_formatting')} ({profile})…"
            try:
                if profile == "Verbatim":
                    vocab = self._vocab_list()
                    base = self._clean_base(parsed.text, vocab, hk)
                    # One call, two channels: a whole-utterance repunctuation
                    # (accepted only if guard_verbatim proves it merely deleted
                    # characters and changed marks) plus a homophone edit list.
                    with self.timings.measure("ai"):
                        out = self.llm.propose_cleanup(base, vocab=vocab)
                    guarded = guard_verbatim(base, out["clean"])
                    if out["clean"] and guarded is base:
                        log("route", "verbatim rewrite REJECTED by guard")
                    formatted = apply_edits(guarded, out["edits"], vocab=vocab)
                    log("route", f"llm cleanup ({self.llm.model}) edits={len(out['edits'])}")
                else:
                    with self.timings.measure("ai"):
                        formatted = self.llm.format_text(parsed.text, profile,
                                                         vocab=self._vocab_list())
                    if hk:
                        formatted = to_hk(formatted)
                    log("route", f"llm rewrite ({profile}, {self.llm.model})")
                self._model_status()
            except LLMUnavailable as exc:
                formatted = self._clean_base(parsed.text, self._vocab_list(), hk)
                log("route", f"quick_clean + hotwords fallback — {exc}")
                explanation = self._model_status(exc)
                notice = explanation if explanation == tr("studio_too_long") else tr("studio_offline")
                self._updates.put(("toast", {"text": notice, "icon": "exclamationmark.circle.fill"}))
        elif parsed.text:
            formatted = self._clean_base(parsed.text, self._vocab_list(), hk)
            log("route", "quick_clean + hotwords (LLM disabled)")

        if output_language != "auto" and "allcaps" in parsed.actions:
            formatted = formatted.upper()

        # Structured's punctuation IS its structure — stripping it would
        # destroy the headings and numbered lists, so the toggle is Verbatim-only.
        if (not self.config.get("punctuation") and formatted
                and profile == "Verbatim"):
            formatted = strip_punctuation(formatted)

        if formatted:
            self._deliver(raw, formatted, app_name, profile, parsed.press_enter)
        play("done", self.config.get("sounds"))
        self.state = "idle"

    def _process_generation(self, audio):
        """Content-generation pipeline: ASR captures the REQUEST, the LLM
        writes the content, and the result is pasted like a dictation.

        Unlike _process_audio there is no deterministic degradation: without
        the LLM there is nothing to paste, so a failure reports and inserts
        NOTHING rather than pasting the user's own request into their app.
        """
        output_language = self.config.get("output_language")
        raw = self._transcribe(audio)
        if not raw.strip():
            self.state = "idle"
            self.state_msg = tr("status_heard_nothing")
            self._updates.put(("toast", {"text": self.state_msg, "icon": "waveform"}))
            return

        request = parse_voice_commands(
            apply_dictionary(raw, self.config.get("dictionary"))).text
        if not request:
            self.state = "idle"
            self.state_msg = tr("status_heard_nothing")
            self._updates.put(("toast", {"text": self.state_msg, "icon": "waveform"}))
            return

        app_name = self._session_app
        vocab = self._vocab_list()
        self.state = "generating"
        self.state_msg = tr("status_generating")
        try:
            with self.timings.measure("ai"):
                questions = self.llm.plan_generation(request, vocab=vocab,
                                                     output_language=output_language)
            answers = []
            if questions:
                with self.timings.measure("questions"):
                    answers = self._ask_clarify(questions)
                # Only a panel failure returns None. Esc and a timeout both
                # come back with the answers so far and still generate.
                if answers is None:
                    self.state = "idle"
                    self.state_msg = tr("status_gen_cancelled")
                    return
                self.state = "generating"
                self.state_msg = tr("status_generating")
            with self.timings.measure("ai"):
                out = self.llm.generate(request, questions=questions,
                                        answers=answers, vocab=vocab,
                                        output_language=output_language)
        except LLMUnavailable as exc:
            self.state_msg = self._model_status(exc)
            self.state = "error"
            play("error", self.config.get("sounds"))
            return

        # NOT an unconditional to_hk(): traditional_hk exists because ASR
        # emits simplified for Cantonese dictation, and forcing s2hk here
        # would silently overrule the user when they ask for simplified.
        # Convert only when they actually named a script, because the model
        # does not reliably honour that instruction on its own.
        script = requested_script(answers) if output_language == "auto" else None
        if script == "simplified":
            out = to_simplified(out)
        elif script == "traditional":
            out = to_hk(out)
        if not out.strip():
            self.state = "error"
            self.state_msg = tr("status_gen_empty")
            play("error", self.config.get("sounds"))
            return

        self._model_status()
        self._deliver(request, out, app_name, "Generate")
        play("done", self.config.get("sounds"))
        self.state = "idle"

    def _deliver(self, raw, text, app_name, profile, send=False):
        # A studio recording is a draft. In an external app, a focus change
        # during inference must never type the result into an unrelated window.
        with self.timings.measure("delivery"):
            copy = self.config.get("copy_only")
            if self._local_session and not copy:
                path = "studio"
            elif copy or self._target_pid is None or frontmost_pid() != self._target_pid:
                copy_to_clipboard(text)
                path = "clipboard"
            else:
                path = insert(text, **self._typing_opts())
            if send and path in ("paste", "type") and frontmost_pid() == self._target_pid:
                press_enter()
        log("insert", f"path={path} chars={len(text)}")
        self._last_inserted, self._last_insert_path = text, path
        self._last_target = self._target_pid
        row_id = self.history.add(raw, text, app_name, profile, self.asr.engine_name)
        self._updates.put(("dirty", None))
        if self._local_session:
            row = self.history.get(row_id)
            if row:
                self._updates.put(("result", row))
        if path in ("clipboard-no-perm", "clipboard"):
            self._updates.put(("toast", {"text": tr("notify_copied_title"), "icon": "doc.on.doc"}))
        self.state_msg = tr("status_ready")

    def _reinsert(self, text, pid):
        if pid != frontmost_pid() or pid == os.getpid() or self.config.get("copy_only"):
            copy_to_clipboard(text)
            path = "clipboard"
        else:
            path = insert(text, **self._typing_opts())
        if path not in ("paste", "type"):
            self._updates.put(("toast", {"text": tr("notify_copied_title"), "icon": "doc.on.doc"}))

    def _ask_clarify(self, questions):
        req = ClarifyRequest(questions)
        self.state = "clarifying"
        self.state_msg = tr("status_clarifying")
        self._updates.put(("clarify", req))
        if not req.done.wait(CLARIFY_TIMEOUT * len(questions) + 10):
            # A stalled main loop cannot guarantee that the panel lost focus.
            req.resolve("cancelled")
        return None if req.state == "cancelled" else req.answers

    def _show_clarify(self, req):
        self.hotkeys.set_suppressed(True)
        self._question_serial += 1
        req.state = "shown"
        req.extend_deadline()
        q = req.questions[req.index]
        try:
            self.ui.send("question", {"serial": self._question_serial, "index": req.index + 1,
                                      "count": len(req.questions), "question": q["question"],
                                      "options": q["options"]})
        except Exception:
            self._finish_clarify(req, "cancelled")

    def _answer(self, choice):
        req = self._clarify_req
        if not req or req.done.is_set():
            return
        if choice == "skip":
            self._finish_clarify(req, "skipped")
            return
        if choice.startswith("opt:"):
            index = int(choice[4:])
            options = req.questions[req.index]["options"]
            if not 0 <= index < len(options):
                return
            answer = options[index]
        elif choice.startswith("other:") and choice[6:].strip():
            answer = choice[6:].strip()
        else:
            return
        req.answers.append(answer)
        req.index += 1
        if req.index == len(req.questions):
            self._finish_clarify(req, "answered")
        else:
            self._show_clarify(req)

    def _poll_clarify(self):
        req = self._clarify_req
        if req and (req.done.is_set() or req.expired()):
            self._finish_clarify(req, "timeout")

    def _finish_clarify(self, req, state):
        self._clarify_req = None
        self._clarify_pending = (req, state)
        self.ui.send("dismissQuestion")

    def _resolve_clarify(self):
        # Swift sends this acknowledgement only after NSPanel.orderOut.
        if self._clarify_pending:
            req, state = self._clarify_pending
            self._clarify_pending = None
            self.hotkeys.set_suppressed(False)
            req.resolve(state, req.answers)

    def _cancel_capture(self):
        if self._capture_session:
            self.hotkeys.cancel_capture()
        self._capture_session = self._capture_kind = None

    def _poll_capture(self):
        session = self._capture_session
        if session is None:
            return
        if session.state == "waiting":
            if time.monotonic() > self._capture_deadline:
                self._cancel_capture()
            return
        kind = self._capture_kind
        self._cancel_capture()
        if session.state != "done":
            return
        result = session.result
        changes = {("ptt_key" if kind == "ptt" else kind + "_hotkey"): result}
        if kind == "ptt":
            changes["generate_hotkey"] = retarget_hold(
                self.config.get("generate_hotkey"), self.config.get("ptt_key"), result)
        if self._save_shortcuts(changes):
            shown = pretty_key(result) if kind == "ptt" else pretty_combo(result)
            self._toast(tr("cap_saved", key=shown))

    def _save_shortcuts(self, changes):
        values = [changes.get(k, self.config.get(k))
                  for k in ("ptt_key", "toggle_hotkey", "generate_hotkey")]
        try:
            validate_shortcuts(*values)
            self.config.update(changes)
            self.hotkeys.update(*values)
        except ValueError:
            self._toast(tr("studio_key_conflict"))
            return False
        except OSError:
            self._toast(tr("studio_save_failed"))
            return False
        self._preferences()
        return True

    def _build_asr_router(self, local=None):
        c = self.config
        local = local or SenseVoiceEngine()
        remote = RemoteQwenASRBackend.from_config(c)
        # asr_engine "qwen3" -> remote-primary auto; "sensevoice" -> local-only.
        backend = "auto" if c.get("asr_engine") == "qwen3" else "local"
        return ASRRouter(
            local=local, remote=remote, backend=backend,
            threshold=c.get("fallback_threshold"),
            cooldown=c.get("fallback_cooldown"),
            notify=self._on_asr_switch,
        )

    def _on_asr_switch(self, event, engine):
        self._asr_fallback = event == "fallback"
        key = "fallback" if self._asr_fallback else "reconnect"
        self._notify(tr(f"notify_asr_{key}_title"), tr(f"notify_asr_{key}_body"))

    def _build_router(self):
        c = self.config
        remote = VLLMBackend.from_config(c)
        return LLMRouter(
            local=None, remote=remote,
            backend="remote",
            threshold=c.get("fallback_threshold"),
            cooldown=c.get("fallback_cooldown"),
        )

    def _typing_opts(self) -> dict:
        """Typewriter arguments for insert(), straight from the config."""
        return {"typing": bool(self.config.get("typing_effect")),
                "cps": float(self.config.get("typing_cps"))}

    def _vocab_list(self) -> list:
        return vocab_terms(self.config.get("dictionary"),
                           self.config.get("hotwords"))


def main():
    app = WhisperFlowApp()
    try:
        NSApplication.sharedApplication().run()
    finally:
        app.hotkeys.stop()
