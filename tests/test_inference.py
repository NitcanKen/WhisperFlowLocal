"""Client-side inference policies and safe recording lifecycle."""
import sqlite3
import stat

import numpy as np
import soundfile as sf

from whisperflow_local.audio import save_wav
from whisperflow_local.history import History
from whisperflow_local.inference import SMART_LIMIT, Timings, generation_options, speech_hints


def test_only_declared_terms_are_sent_and_new_words_have_priority():
    words = [f"topic-{i:03}" for i in range(38)]
    recent = [{"app": "Editor", "formatted": "confidential phrase plus topic-000"}]
    picked = speech_hints(words, "smart", recent=recent, app="Editor")
    assert len(picked) == SMART_LIMIT
    assert picked[0] == words[0] and picked[-4:] == words[-4:]
    assert picked == [word for word in words if word in picked]
    assert speech_hints(words, "off", recent=recent) == []
    assert speech_hints(words, "all") == words


def test_active_app_breaks_ties_for_competing_hints():
    words = [f"tag{i:03}" for i in range(25)]
    recent = [{"app": "Editor", "formatted": words[0]}, {"app": "Notes", "formatted": words[1]}]
    recent.extend({"app": "", "formatted": word} for word in words[2:])
    picked = speech_hints(words, "smart", recent=recent, app="Editor")
    assert words[0] in picked
    # Make all but one slot compete between names in different apps.
    recent = [{"app": "Editor", "formatted": words[0]},
              {"app": "Notes", "formatted": words[1]}] + [
        {"app": "", "formatted": " ".join(words[2:])} for _ in range(6)]
    assert words[1] not in speech_hints(words, "smart", recent=recent, app="Editor")
    assert words[0] not in speech_hints(words, "smart", recent=recent, app="Notes")


def test_hint_filter_and_prompt_size_limits():
    assert speech_hints([" Text ", "TEXT", "x" * 81, "", "\t", "a\nb", "<|start|>",
                         "<asr_text>", "中文"], "smart") == ["Text", "中文"]
    words = [f"{i:03}" + "z" * 74 for i in range(110)]
    assert len(", ".join(speech_hints(words, "smart"))) <= 640
    assert len(", ".join(speech_hints(words, "all"))) <= 2048
    assert len(speech_hints([str(i) for i in range(200)], "all")) == 100


def test_sampling_respects_task_length_and_user_ceiling():
    def request(task, text="text", preset="auto", ceiling=4096, top_k=0):
        return generation_options(task, text, ceiling, preset, 0.8, 0.85, top_k)
    assert request("cleanup") == {"temperature": 0, "max_tokens": 384}
    assert request("cleanup", "字" * 1000)["max_tokens"] == 4096
    assert request("plan", preset="custom", top_k=12) == {"temperature": 0, "max_tokens": 4096}
    assert request("write") == {"temperature": 0.5, "top_p": 0.9, "max_tokens": 4096}
    assert request("write", preset="fast")["max_tokens"] == 1024
    assert request("structured")["max_tokens"] == 2048
    assert request("translate", ceiling=64)["max_tokens"] == 64
    assert request("write", preset="custom", top_k=8) == {
        "temperature": 0.8, "top_p": 0.85, "top_k": 8, "max_tokens": 4096}
    assert "top_k" not in request("structured", preset="custom")


def test_percentiles_exclude_question_wait_and_count_recovered_errors():
    now = 0
    stats = Timings(lambda: now)
    for i in range(101):
        stats.begin()
        with stats.measure("ai"):
            now += i / 1000
        with stats.measure("questions"):
            now += 9
        with stats.measure("ai"):
            now += 0.01
        if i in (0, 100):
            stats.current.update(failed=True, fallback=True)
        result = stats.finish(failed=(i == 76))
    assert result == {"count": 100, "failed": 2, "fallback": 1,
                      "stages": {"ai": [60, 105], "total": [60, 105]}}


def test_legacy_history_migrates_without_guessing_engine(tmp_path):
    path = str(tmp_path / "history.db")
    with sqlite3.connect(path) as conn:
        conn.execute("CREATE TABLE transcriptions (id INTEGER PRIMARY KEY, ts REAL, "
                     "raw TEXT, formatted TEXT, app TEXT, profile TEXT)")
        conn.execute("INSERT INTO transcriptions VALUES (1, 0, 'in', 'out', 'Notes', 'Verbatim')")
    db = History(path)
    assert db.get(1)["engine"] == "" and db.get(1)["formatted"] == "out"
    key = db.add("test", "Test", "Notes", "Verbatim", "qwen3")
    db.restore(db.selected([1, key], remove=True))
    db.close()
    db = History(path)
    assert db.count() == 2 and db.get(key)["engine"] == "qwen3"
    db.close()


def test_new_recording_atomic_private_and_readable(tmp_path):
    wav = tmp_path / "last.wav"
    save_wav(np.zeros(1200), str(wav))
    with wav.open("rb") as handle:
        previous = wav.read_bytes()
        save_wav(np.ones(2400) / 2, str(wav))
        assert handle.read() == previous
    assert sf.info(wav).frames == 2400
    assert stat.S_IMODE(wav.stat().st_mode) == 0o600
    assert list(tmp_path.iterdir()) == [wav]


def test_glossary_echo_detector_leaves_normal_mentions_alone():
    from whisperflow_local.inference import looks_like_glossary
    hints = ["PaperKit", "測試", "Index", "Studio", "SwiftUI"]
    assert looks_like_glossary("PaperKit、測試，Index，Studio。", hints)
    assert not looks_like_glossary("我想用 SwiftUI 寫呢個 Studio", hints)
    assert not looks_like_glossary("PaperKit 測試 Index Studio 係我想試嘅幾個名，幫我揀一個", hints)
    assert not looks_like_glossary("PaperKit 測試", hints[:2])


def test_vad_rejects_only_confirmed_silence(monkeypatch):
    from types import SimpleNamespace
    from whisperflow_local.asr import SenseVoiceEngine
    engine = SenseVoiceEngine()
    audio = np.ones(8000) * 0.01
    assert not engine.has_speech(np.zeros(8000)) and engine.has_speech(audio)
    engine._model = SimpleNamespace(vad_model=object(), vad_kwargs={},
                                    inference=lambda *args, **kwargs: [{"value": []}])
    assert not engine.has_speech(audio)
    engine._model.inference = lambda *args, **kwargs: [{"value": [[100, 400]]}]
    assert engine.has_speech(audio)
    monkeypatch.setattr("whisperflow_local.asr.log", lambda *args: None)
    engine._model.inference = lambda *args, **kwargs: 1 / 0
    assert engine.has_speech(audio)
