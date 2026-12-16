"""Output language settings and real network failure paths."""
import pytest

from whisperflow_local.config import Config
from whisperflow_local.llm import LLMUnavailable, VLLMBackend
from whisperflow_local.router import LLMRouter


def test_existing_config_preserves_input_language_and_defaults_to_no_translation(tmp_path):
    path = tmp_path / "config.json"
    path.write_text('{"language":"yue","profile":"Verbatim"}')
    config = Config(str(path))
    assert config.get("output_language") == "auto"
    config.set("output_language", "zh-Hans")
    restored = Config(str(path))
    assert restored.get("output_language") == "zh-Hans"
    assert restored.get("language") == "yue"
    assert restored.get("profile") == "Verbatim"


def test_invalid_saved_output_language_returns_to_follow_speech(tmp_path):
    path = tmp_path / "config.json"
    path.write_text('{"output_language":"unsupported"}')
    assert Config(str(path)).get("output_language") == "auto"


def test_follow_speech_and_empty_input_do_not_contact_a_server():
    backend = VLLMBackend("http://127.0.0.1:1/v1", "unavailable")
    text = "聽日個 project 要 review."
    assert backend.translate(text, "auto") == text
    assert backend.translate("", "en") == ""
    with pytest.raises(ValueError, match="Unsupported output language"):
        backend.translate(text, "unsupported")


def test_translation_and_generation_propagate_real_remote_failure():
    backend = VLLMBackend("http://127.0.0.1:1/v1", "unavailable",
                          connect_timeout=.2, ttft_timeout=.2)
    router = LLMRouter(local=None, remote=backend, backend="remote")
    with pytest.raises(LLMUnavailable):
        router.translate("明天下午開會。", "en")
    with pytest.raises(LLMUnavailable):
        router.plan_generation("寫一封通知會議時間的信", output_language="en")
    with pytest.raises(LLMUnavailable):
        router.generate("寫一封通知會議時間的信", output_language="en")
