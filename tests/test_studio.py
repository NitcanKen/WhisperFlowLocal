"""Desktop boundaries. No live input, user data or private inference in this suite."""
import json
import queue
from types import SimpleNamespace

import pytest

import whisperflow_local.app as application
from whisperflow_local.app import WhisperFlowApp
from whisperflow_local.clarify import ClarifyRequest
from whisperflow_local.config import Config
from whisperflow_local.history import History
from whisperflow_local.studio import edit_word, preference_snapshot


@pytest.fixture
def studio(tmp_path, monkeypatch):
    cfg = Config(str(tmp_path / "prefs.json"))
    history = History(str(tmp_path / "history.sqlite3"))
    transmissions = []
    ui = SimpleNamespace(
        send=lambda name, value=None: transmissions.append((name, value)),
        events=queue.SimpleQueue(), level=lambda _: None)
    monkeypatch.setattr(application, "Config", lambda: cfg)
    monkeypatch.setattr(application, "History", lambda: history)
    monkeypatch.setattr(application, "NativeStudio", lambda *args, **kwargs: ui)
    control = WhisperFlowApp(testing=True)
    control.state = "idle"
    control.transmissions = transmissions
    yield control
    history.close()


def test_preferences_exclude_private_configuration(studio):
    for key in ("vllm_url", "vllm_api_key", "qwen_asr_url", "qwen_asr_api_key", "arbitrary"):
        studio.config.set(key, "not-for-the-ui")
    snapshot = preference_snapshot(studio.config)
    assert "not-for-the-ui" not in json.dumps(snapshot)
    assert snapshot["profile"] == "Verbatim"
    assert snapshot["generate"].startswith("⇧")


@pytest.mark.parametrize("key,value", [
    ("vllm_url", "changed"), ("asr_engine", "other"), ("copy_only", 0),
    ("profile", "Raw"), ("language", "zh-Hans"), ("output_language", "mixed"),
])
def test_native_settings_accept_only_public_inputs(studio, key, value):
    previous = studio.config.get(key)
    studio._handle(dict(action="set", key=key, value=value))
    assert studio.config.get(key) == previous


def test_settings_route_persists_independent_choices(studio):
    for key, value in [("profile", "Structured"), ("language", "mixed"),
                       ("output_language", "en"), ("sounds", False)]:
        studio._handle(dict(action="set", key=key, value=value))
    disk = Config(studio.config.path)
    assert (disk.get("profile"), disk.get("language"), disk.get("output_language"),
            disk.get("sounds")) == ("Structured", "mixed", "en", False)


def test_terms_and_replacements_are_distinct(studio):
    cfg = studio.config
    assert edit_word(cfg, " 蘋果 ", "")
    assert not edit_word(cfg, "蘋果", "")
    assert edit_word(cfg, "蘋果", "Apple")
    assert edit_word(cfg, "蘋果", "Apple Inc.")
    assert not edit_word(cfg, "蘋果", "Apple", remove=True)
    assert edit_word(cfg, "蘋果", "Apple Inc.", remove=True)
    assert "蘋果" in Config(cfg.path).get("hotwords")


def test_history_uses_stable_identity_and_literal_search(studio):
    db = studio.history
    first = db.add("開會", "50% today", "TextEdit", "Verbatim")
    second = db.add("abc", "Review the PR", "Mail", "Generate")
    third = db.add("123", "ok", "Notes", "Structured")
    assert db.recent(query="開會") == db.recent(query="%") == [db.get(first)]
    assert db.recent(query="mail") == db.recent(query="review") == [db.get(second)]
    listing = studio._library_snapshot("", 2)
    assert listing["count"] == 3 and listing["more"] and len(listing["rows"]) == 2
    assert studio._library_snapshot("abc", 60)["latest"][0]["id"] == third
    studio._handle({"action": "delete", "id": second})
    assert db.count() == 2 and db.get(second) is None
    studio._handle({"action": "clear"})
    assert db.count() == 0


def test_studio_result_does_not_type_or_send(studio, monkeypatch):
    def unexpected(*args, **kwargs):
        pytest.fail("Studio drafts must not inject input or change the clipboard")
    for name in ("insert", "copy_to_clipboard", "press_enter"):
        monkeypatch.setattr(application, name, unexpected)
    studio._local_session = True
    studio._deliver("input", "draft", "WhisperFlow", "Generate", send=True)
    studio._refresh_ui()
    assert ("result", studio.history.recent()[0]) in studio.transmissions
    assert studio._last_insert_path == "studio"


def test_target_switch_copies_without_auto_send(studio, monkeypatch):
    copied = []
    monkeypatch.setattr(application, "frontmost_pid", lambda: 41)
    monkeypatch.setattr(application, "copy_to_clipboard", copied.append)
    monkeypatch.setattr(application, "insert", lambda *a, **k: pytest.fail("wrong process"))
    monkeypatch.setattr(application, "press_enter", lambda: pytest.fail("unsafe Return"))
    studio._target_pid = 42
    studio._deliver("input", "draft", "Notes", "Verbatim", send=True)
    studio._reinsert("again", 42)
    assert copied == ["draft", "again"]


def test_target_still_active_inserts_once_and_sends(studio, monkeypatch):
    events = []
    monkeypatch.setattr(application, "frontmost_pid", lambda: 42)
    monkeypatch.setattr(application, "insert", lambda text, **opts: events.append(text) or "type")
    monkeypatch.setattr(application, "press_enter", lambda: events.append("return"))
    studio._target_pid = 42
    studio._deliver("input", "result", "Notes", "Verbatim", send=True)
    assert events == ["result", "return"]


def test_scope_and_order_of_clarify_events(studio):
    question = {"question": "Which language?", "options": ["English", "廣東話"]}
    req = ClarifyRequest([question, question])
    studio._updates.put(("clarify", req))
    studio._refresh_ui()
    assert studio.hotkeys._suppressed
    studio._handle({"action": "answer", "serial": 1, "choice": "opt:1"})
    studio._handle({"action": "answer", "serial": 1, "choice": "opt:0"})
    assert req.answers == ["廣東話"] and req.index == 1
    studio._handle({"action": "answer", "serial": 2, "choice": "skip"})
    assert not req.done.is_set() and studio.hotkeys._suppressed
    assert studio.transmissions[-1][0] == "dismissQuestion"
    studio._handle({"action": "closed"})
    assert req.done.is_set() and req.state == "skipped"
    assert req.answers == ["廣東話"] and not studio.hotkeys._suppressed


def test_shortcut_capture_retargets_generate(studio):
    from pynput.keyboard import Key
    studio._handle({"action": "capture", "key": "ptt"})
    studio.hotkeys._on_press(Key.f18)
    studio._refresh_ui()
    assert studio.config.get("ptt_key") == "f18"
    assert studio.config.get("generate_hotkey") == "<shift>+<f18>"
    assert studio._capture_kind is None


def test_theme_controls_persist_without_changing_dictation(studio):
    for key, value in (("theme", "ink"), ("appearance", "dark"), ("motion", "reduced"),
                       ("typing_cps", 92), ("traditional_hk", False)):
        studio._handle(dict(action="set", key=key, value=value))
    for key, value in (("theme", "invalid"), ("typing_cps", 0), ("typing_cps", True)):
        studio._handle(dict(action="set", key=key, value=value))
    prefs = preference_snapshot(Config(studio.config.path))
    assert (prefs["theme"], prefs["appearance"], prefs["motion"]) == ("ink", "dark", "reduced")
    assert prefs["typing_cps"] == 92 and not prefs["traditional_hk"]
    assert prefs["output_language"] == "auto" and prefs["asr_engine"] == "sensevoice"


def test_all_results_include_unloaded_pages_and_restore_order(studio):
    history = studio.history
    other = history.add("other", "unrelated", "", "")
    for i in range(64):
        history.add(str(i), f"100% {i}", "", "")
    snapshot = studio._library_snapshot("%", 60)
    ids = snapshot["matching"]
    assert len(snapshot["rows"]) == 60 and len(ids) == 64 and snapshot["more"]
    original = history.recent(100)
    assert history.selected(ids[::-1]) == original[:-1]
    deleted = history.selected(ids + ids + [None, True, str(other)], remove=True)
    assert history.recent() == [history.get(other)]
    history.restore(deleted)
    assert history.recent(100) == original


def test_vocabulary_edits_preserve_sibling_and_reject_stale_pair(studio):
    def word(name, result=""):
        return dict(source=name, replacement=result)
    def saved():
        return preference_snapshot(Config(studio.config.path))["words"]
    same, pair = word("同音"), word("同音", "同音字")
    for item in (same, pair, word("朋友")):
        studio._handle(dict(action="word", **item))
    studio._handle(dict(action="editWord", words=[same], new=word("朋友")))
    assert same in saved()
    updated = word("同音", "新版本")
    studio._handle(dict(action="editWord", words=[pair], new=updated))
    studio._handle(dict(action="removeWords", words=[pair, same, word("朋友")]))
    assert updated in saved() and same not in saved() and word("朋友") not in saved()
    kind, removal = studio.transmissions[-1]
    assert kind == "removal" and removal["count"] == 2
    studio._handle(dict(action="undoRemoval", id=removal["id"] - 1))
    assert same not in saved()
    studio._handle(dict(action="undoRemoval", id=removal["id"]))
    assert same in saved() and updated in saved() and word("朋友") in saved()


def test_undo_expires_and_clear_cannot_resurrect_removed_rows(studio, monkeypatch):
    studio._offer_undo("history", [], 1)
    expires = studio._last_removal[0]
    with monkeypatch.context() as patch:
        patch.setattr(application.time, "monotonic", lambda: expires + 1)
        studio._handle(dict(action="undoRemoval", id=studio._removal_id))
    assert studio._library_requests.empty()
    studio._updates.put(("removed", (studio._clear_epoch, [dict(id=1)])))
    studio._handle(dict(action="clear"))
    studio._refresh_ui()
    assert studio._last_removal is None


@pytest.mark.parametrize("ptt_first", [False, True])
def test_generate_capture_in_either_modifier_order(studio, ptt_first):
    from pynput.keyboard import Key
    studio._handle(dict(action="disableKey", key="generate"))
    assert not studio.config.get("generate_hotkey")
    studio._handle(dict(action="capture", key="generate"))
    keys = [Key.alt_r, Key.shift] if ptt_first else [Key.shift, Key.alt_r]
    for key in keys:
        studio.hotkeys._on_press(key)
    studio._refresh_ui()
    assert studio._capture_kind == "generate"
    for key in reversed(keys):
        studio.hotkeys._on_release(key)
    studio._refresh_ui()
    assert studio.config.get("generate_hotkey") == "<shift>+<alt_r>"
    assert not studio._save_shortcuts({"generate_hotkey": "<alt_r>"})
    assert not studio._save_shortcuts({"generate_hotkey": "<cmd>+d"})
    assert studio.config.get("generate_hotkey") == "<shift>+<alt_r>"
    assert studio._controls.empty()


def draft(studio, key="llm"):
    studio._handle(dict(action="editModel", key=key))
    event, payload = studio.transmissions[-1]
    assert event == "modelDraft" and payload["kind"] == key
    return payload


def save_model(studio, fields, key="llm"):
    studio._handle(dict(action="saveModel", key=key, fields=fields, id="request"))
    event, reply = studio.transmissions[-1]
    assert event == "modelReply" and reply["id"] == "request"
    return reply["status"]


@pytest.mark.parametrize("kind,prefix", [("llm", "vllm"), ("asr", "qwen_asr")])
def test_private_server_editor_and_live_reconfiguration(studio, kind, prefix, monkeypatch):
    monkeypatch.delenv("WHISPERFLOW_" + prefix.upper() + "_API_KEY", raising=False)
    local = studio.asr.local
    fields = draft(studio, kind)["values"].copy()
    fields.update(url="http://localhost:9001/v1/", model="custom/model-v2",
                  keyAction="replace", token="secret-test-token")
    fields.update({"max_tokens": "128"} if kind == "llm" else {"fallback_cooldown": "0"})
    assert save_model(studio, fields, kind) == "saved"
    remote = getattr(studio, kind).remote
    assert remote.model == "custom/model-v2" and remote.base_url == "http://localhost:9001/v1"
    assert studio.asr.local is local and studio.asr.backend == "local"
    assert Config(studio.config.path).get(prefix + "_api_key") == "secret-test-token"
    current = draft(studio, kind)
    assert current["credential"] == "stored"
    assert "secret-test-token" not in json.dumps(studio.transmissions)
    new_server = dict(current["values"], url="https://new.example/v1")
    assert save_model(studio, new_server, kind) == "keyChanged"
    assert getattr(studio, kind).remote is remote
    assert save_model(studio, dict(new_server, keyAction="remove"), kind) == "saved"
    assert studio.config.get(prefix + "_api_key") == ""


def test_environment_key_cannot_be_redirected_or_disclosed(studio, monkeypatch):
    monkeypatch.setenv("WHISPERFLOW_VLLM_API_KEY", "private-from-environment")
    entry = draft(studio)
    assert entry["credential"] == "environment"
    fields = entry["values"]
    assert save_model(studio, dict(fields, url="https://another.example/v1")) == "environment"
    assert save_model(studio, dict(fields, keyAction="remove")) == "environment"
    assert save_model(studio, dict(fields, model="new-id")) == "saved"
    assert "private-from-environment" not in json.dumps(studio.transmissions)


@pytest.mark.parametrize("field,value", [
    ("url", "file:///tmp/model"), ("url", "https://name:password@example.test/v1"),
    ("url", "https://example.test/v1?key=hidden"), ("model", "  "), ("max_tokens", "0.5"),
    ("connect_timeout", "nan"), ("total_timeout", "inf"), ("ttft_timeout", "-1"),
    ("reasoning_effort", "high"),
])
def test_model_validation_is_atomic(studio, field, value):
    before = studio.llm
    fields = dict(draft(studio)["values"], model="a-different-model")
    fields[field] = value
    assert save_model(studio, fields) == field
    assert studio.llm is before
    assert studio.config.get("vllm_model") == before.remote.model


def test_model_save_rejects_busy_or_unwritable_configuration(studio, monkeypatch):
    studio.config.save()
    before = studio.llm
    fields = dict(draft(studio)["values"], model="new-id")
    studio.state = "recording"
    assert save_model(studio, fields) == "busy"
    studio.state = "idle"
    def fail_replace(*args):
        raise OSError("private file path")
    monkeypatch.setattr("whisperflow_local.config.os.replace", fail_replace)
    assert save_model(studio, fields) == "storage"
    assert studio.llm is before and studio.config.get("vllm_model") == before.remote.model
    assert Config(studio.config.path).get("vllm_model") == before.remote.model
    assert "private file path" not in str(studio.transmissions)


def test_discovery_only_queries_the_catalogue_and_ignores_stale_results(studio, monkeypatch):
    from whisperflow_local.model_settings import discover_models
    import requests
    response = requests.Response()
    response.status_code = 200
    response._content = b'{"data":[{"id":"b"},{"id":"a"},{"id":"b"},{"id":"Bearer private-token"}]}'
    response._content_consumed = True
    def get(url, **kwargs):
        assert url == "https://example.test/v1/models"
        assert kwargs.pop("headers")["Authorization"] == "Bearer private-token"
        assert kwargs == {"timeout": (2, 8), "allow_redirects": False}
        return response
    monkeypatch.setattr(requests, "get", get)
    args = ("https://example.test/v1", "old", "private-token", 2)
    assert discover_models(*args) == ("missing", ["a", "b"])
    studio._check_connection(studio.llm, args)
    assert save_model(studio, dict(draft(studio)["values"], model="new-id")) == "saved"
    studio._refresh_ui()
    assert ("connection", "missing") not in studio.transmissions
    response.status_code = 401
    assert discover_models(*args) == ("unauthorized", [])
    response.status_code = 307
    assert discover_models(*args) == ("unavailable", [])


def test_bulk_copy_uses_visible_order_and_clear_wins_over_inflight_undo(studio):
    ids = [studio.history.add(f"raw-{i}", f"formatted-{i}", "Notes", "Verbatim") for i in range(3)]
    studio._handle(dict(action="copyMany", ids=[ids[0], ids[2]]))
    studio._history_action(*studio._library_requests.get_nowait())
    studio._refresh_ui()
    assert ("clipboard", "formatted-2\n\nformatted-0") in studio.transmissions
    assert studio.history.count() == 3
    studio._handle(dict(action="deleteMany", ids=ids[:2]))
    studio._history_action(*studio._library_requests.get_nowait())
    studio._refresh_ui()
    assert studio.history.count() == 1
    studio._library_requests.get_nowait()  # refresh produced by the delete
    studio._handle(dict(action="undoRemoval", id=studio._removal_id))
    pending = studio._library_requests.get_nowait()
    assert pending[0] == "restore"
    studio._handle(dict(action="clear"))
    studio._history_action(*pending)
    assert studio.history.count() == 0


@pytest.mark.parametrize("field,value", [
    ("preset", "unknown"), ("temperature", "nan"), ("temperature", "2.01"),
    ("top_p", "0"), ("top_p", "1.1"), ("top_k", "1.5"), ("top_k", "65"),
])
def test_custom_sampling_rejects_invalid_edits(studio, field, value):
    fields = dict(draft(studio)["values"], preset="custom")
    fields[field] = value
    assert save_model(studio, fields) == field
    assert studio.llm.remote.preset == "auto"


def test_sampling_round_trip_and_hidden_fields(studio):
    fields = dict(draft(studio)["values"], preset="custom", temperature="0.75", top_p="0.8", top_k="15")
    assert save_model(studio, fields) == "saved"
    assert studio.llm.remote.top_k == 15 and studio.llm.remote.temperature == 0.75
    assert Config(studio.config.path).get("vllm_top_p") == 0.8
    fields.update(preset="auto", temperature="invalid")
    assert save_model(studio, fields) == "saved"
    assert studio.llm.remote.preset == "auto" and studio.llm.remote.temperature == 0.75
    speech = dict(draft(studio, "asr")["values"], temperature="1.01")
    assert save_model(studio, speech, "asr") == "temperature"
    assert studio.asr.remote.temperature == 0
    speech.update(temperature="0.1")
    assert save_model(studio, speech, "asr") == "saved"
    assert studio.asr.remote.temperature == 0.1


def test_qwen_does_not_force_fuzzy_replacements_after_asr(studio, monkeypatch, tmp_path):
    import numpy as np
    studio.config.update({"llm_enabled": False, "sounds": False, "hotwords": ["識別"],
                          "dictionary": [{"from": "hello", "to": "Hi"}]})
    monkeypatch.setattr(application.paths, "AUDIO_TMP", str(tmp_path / "audio.wav"))
    studio._local_session = True
    studio.asr.set_engine("qwen3")
    calls = []

    def speech(wav, language, context):
        calls.append(context)
        return "hello 轉咗做適別語言"

    monkeypatch.setattr(studio.asr.remote, "transcribe", speech)
    studio._process_audio(np.ones(16000) * 0.1)
    row = studio.history.recent()[0]
    assert row["engine"] == "qwen3" and not studio._asr_fallback
    assert row["formatted"] == "Hi 轉咗做適別語言"
    assert calls == [["Hi", "識別"]]

    def unavailable(*args):
        raise application.ASRUnavailable()

    monkeypatch.setattr(studio.asr.remote, "transcribe", unavailable)
    monkeypatch.setattr(studio.asr.local, "transcribe", speech)
    studio._process_audio(np.ones(16000) * 0.1)
    row = studio.history.recent()[0]
    assert row["engine"] == "sensevoice" and studio._asr_fallback
    assert row["formatted"] == "Hi 轉咗做識別語言"
    assert row["raw"] == "hello 轉咗做適別語言"


def test_comparison_uses_identical_audio_and_no_llm_or_insertion(studio, tmp_path, monkeypatch):
    path = tmp_path / "recording.wav"
    path.write_bytes(b"unchanged")
    monkeypatch.setattr(application.paths, "AUDIO_TMP", str(path))
    studio.config.update({"hotwords": ["SwiftUI"], "dictionary": [], "qwen_asr_temperature": 0.4})
    studio.asr.set_engine("qwen3")
    calls = []

    def record(backend, audio, language, context=None):
        calls.append((audio, language, context, backend.temperature))
        return "SwiftUI" if context else "swift you eye"

    monkeypatch.setattr(application.RemoteQwenASRBackend, "transcribe_bytes", record)
    studio._handle(dict(action="hintInfo"))
    sample = studio.transmissions[-1][1]["sample"]
    assert sample and not calls
    studio._handle(dict(action="compareHints", sample=sample, id="one"))
    assert studio._updates.get(timeout=2) == ("hintResult", {
        "id": "one", "status": "ok", "before": "swift you eye", "after": "SwiftUI", "terms": ["SwiftUI"]})
    assert calls == [(b"unchanged", "auto", None, 0), (b"unchanged", "auto", ["SwiftUI"], 0)]
    assert studio.history.count() == 0 and not studio.timings.rows and studio.state == "idle"
    assert not studio._compare_lock.locked()


def test_comparison_refuses_changed_recording_or_disabled_hints(studio, tmp_path, monkeypatch):
    path = tmp_path / "recording.wav"
    monkeypatch.setattr(application.paths, "AUDIO_TMP", str(path))
    assert not studio._hint_info()["sample"]
    path.write_bytes(b"before")
    sample = studio._hint_info()["sample"]
    monkeypatch.setattr(application.RemoteQwenASRBackend, "transcribe_bytes",
                        lambda *args: pytest.fail("unexpected audio upload"))
    request = dict(action="compareHints", sample=sample, id="test")
    studio._handle(request)
    assert studio.transmissions[-1][1]["status"] == "busy"  # local only
    studio.asr.set_engine("qwen3")
    path.write_bytes(b"new speech")
    studio._handle(request)
    assert studio._updates.get(timeout=2)[1]["status"] == "changed"
    studio._handle(dict(action="set", key="speech_hints", value="off"))
    request["sample"] = studio._hint_info()["sample"]
    studio._handle(request)
    assert studio._updates.get(timeout=2)[1]["status"] == "empty"
    assert not studio._compare_lock.locked()


def test_comparison_offline_releases_slot_and_never_falls_back(studio, tmp_path, monkeypatch):
    path = tmp_path / "recording.wav"
    path.write_bytes(b"speech")
    monkeypatch.setattr(application.paths, "AUDIO_TMP", str(path))
    studio.asr.set_engine("qwen3")

    def offline(*args):
        raise application.ASRUnavailable("private")

    monkeypatch.setattr(application.RemoteQwenASRBackend, "transcribe_bytes", offline)
    monkeypatch.setattr(studio.asr.local, "transcribe", lambda *_: pytest.fail("unexpected fallback"))
    studio._handle(dict(action="compareHints", sample=studio._hint_info()["sample"], id="test"))
    assert studio._updates.get(timeout=2) == ("hintResult", {"id": "test", "status": "offline"})
    assert not studio._compare_lock.locked()


@pytest.mark.parametrize("method", ["_process_audio", "_process_generation"])
def test_no_speech_never_reaches_remote_or_history(studio, tmp_path, monkeypatch, method):
    import numpy as np
    monkeypatch.setattr(application.paths, "AUDIO_TMP", str(tmp_path / "audio.wav"))
    studio.asr.set_engine("qwen3")
    monkeypatch.setattr(studio.asr, "transcribe", lambda *a, **k: pytest.fail("unexpected ASR call"))
    getattr(studio, method)(np.zeros(8000, dtype=np.float32))
    assert studio.state == "idle" and studio.history.count() == 0


def test_glossary_echo_retries_once_without_context(studio, tmp_path, monkeypatch):
    import numpy as np
    monkeypatch.setattr(application.paths, "AUDIO_TMP", str(tmp_path / "audio.wav"))
    studio.asr.set_engine("qwen3")
    words = ["PaperKit", "測試", "Index", "Studio", "SwiftUI"]
    studio.config.update({"hotwords": words, "dictionary": [], "sounds": False, "llm_enabled": False})
    studio._local_session = True
    calls = []

    def recognize(wav, language, context):
        calls.append(context)
        return ", ".join(words) if context else "聽日開會"

    monkeypatch.setattr(studio.asr.remote, "transcribe", recognize)
    studio._process_audio(np.ones(8000) * 0.01)
    assert calls == [words, None]
    assert studio.history.count() == 1 and studio.history.recent()[0]["raw"] == "聽日開會"
