"""Exercise the native windows with app-local events in a disposable home.

Run on a macOS desktop. No microphone, global event tap, clipboard or network.
"""
import os
from pathlib import Path
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))


def exercise():
    import AppKit as kit
    from Foundation import NSDate
    from whisperflow_local.app import WhisperFlowApp
    from whisperflow_local.clarify import ClarifyRequest
    from whisperflow_local.config import Config

    app = kit.NSApplication.sharedApplication()
    app.setActivationPolicy_(kit.NSApplicationActivationPolicyAccessory)
    controller = WhisperFlowApp(testing=True)
    controller.state = "idle"
    threading.Thread(target=controller._library_loop, daemon=True).start()
    controller._handle(dict(action="set", key="ui_language", value="zh-HK"))
    controller.ui.send("show")
    app.finishLaunching()
    window = next(w for w in app.windows() if w.title() == "WhisperFlow")
    window.setFrame_display_((window.frame().origin, (1080, 744)), True)
    window.center()

    def pump(duration=0.5):
        end = time.monotonic() + duration
        while time.monotonic() < end:
            event = app.nextEventMatchingMask_untilDate_inMode_dequeue_(
                kit.NSEventMaskAny, NSDate.dateWithTimeIntervalSinceNow_(0.008),
                kit.NSDefaultRunLoopMode, True)
            if event:
                app.sendEvent_(event)
            controller._refresh_ui()

    def click(x, y, target=window, modifiers=0):
        point = (x, target.frame().size.height - y)
        for kind in (kit.NSEventTypeLeftMouseDown, kit.NSEventTypeLeftMouseUp):
            event = kit.NSEvent.mouseEventWithType_location_modifierFlags_timestamp_windowNumber_context_eventNumber_clickCount_pressure_(
                kind, point, modifiers, time.monotonic(), target.windowNumber(), None, 0, 1, 1.0)
            app.postEvent_atStart_(event, False)
        pump()

    def key(target, chars, code, modifiers=0):
        event = kit.NSEvent.keyEventWithType_location_modifierFlags_timestamp_windowNumber_context_characters_charactersIgnoringModifiers_isARepeat_keyCode_(
            kit.NSEventTypeKeyDown, (0, 0), modifiers, time.monotonic(), target.windowNumber(),
            None, chars, chars, False, code)
        app.postEvent_atStart_(event, False)
        pump()

    def panel(width):
        return next(w for w in app.windows() if w.isVisible() and w.frame().size.width == width)

    pump()
    # A real settings control must round-trip through Swift, Python and Config.
    click(90, 702)
    sound = controller.config.get("sounds")
    click(992, 257)
    assert controller.config.get("sounds") != sound, "Sound switch did not persist"
    click(1000, 456)
    speed = window.firstResponder()
    assert isinstance(speed, kit.NSTextView)
    speed.insertText_replacementRange_("107", (0, len(speed.string())))
    pump()
    key(window, "\r", 36)
    assert Config().get("typing_cps") == 107, "Return should persist the typed speed"

    click(185, 706)
    for x, theme in [(636, "ink"), (885, "tape"), (356, "prism")]:
        click(x, 188)
        assert controller.config.get("theme") == theme, "Theme preview did not apply"

    # A user can type an unlisted model name, even while offline.
    click(955, 55)
    click(965, 340)
    editor = window.attachedSheet()
    assert editor and editor.frame().size.width == 568
    click(208, 283, editor)
    field = editor.firstResponder()
    assert isinstance(field, kit.NSTextView)
    field.insertText_replacementRange_("local/test-model", (0, len(field.string())))
    pump()
    click(512, 503, editor)
    assert not window.attachedSheet()
    assert controller.llm.remote.model == "local/test-model"

    for i in range(3):
        controller.history.add(str(i), f"Test {i}", "TextEdit", "Verbatim")
    controller._refresh_history()
    pump()
    click(90, 189)
    command = kit.NSEventModifierFlagCommand
    click(578, 205, modifiers=command)
    click(578, 375, modifiers=kit.NSEventModifierFlagShift)
    key(window, "\x7f", 51)
    assert window.attachedSheet() and controller.history.count() == 3
    click(201, 109, window.attachedSheet())
    pump()
    assert controller.history.count() == 0
    key(window, "z", 6, command)
    assert controller.history.count() == 3

    # Search deliberately leaves the editor focused. Select must transfer
    # keyboard commands back to the list, including when the filter is active.
    click(395, 119)
    search = window.firstResponder()
    assert isinstance(search, kit.NSTextView)
    search.insertText_replacementRange_("Test 1", (0, 0))
    pump()
    click(1001, 55)
    key(window, "a", 0, command)
    key(window, "\x7f", 51)
    assert window.attachedSheet()
    click(201, 109, window.attachedSheet())
    assert [e["formatted"] for e in controller.history.recent()] == ["Test 2", "Test 0"]
    key(window, "z", 6, command)
    assert controller.history.count() == 3

    click(90, 238)
    words = controller.config.get("dictionary")
    key(window, "a", 0, command)
    key(window, "\x7f", 51)
    assert window.attachedSheet() and words
    click(201, 109, window.attachedSheet())
    assert not controller.config.get("dictionary")
    key(window, "z", 6, command)
    assert controller.config.get("dictionary") == words

    click(90, 145)
    click(983, 57)
    controller.state = "recording"
    controller._session_mode = "generate"
    controller.recorder.level = 0.12
    pump()
    click(650, 224)
    assert controller._controls.get_nowait()[0] == "stop"
    click(90, 189)
    assert panel(390).isVisible(), "HUD missing when recording outside Studio"
    click(90, 144)
    window.performClose_(None)
    pump()
    hud = panel(390)
    assert hud.ignoresMouseEvents() and not hud.canBecomeKeyWindow()
    controller.state = "idle"
    pump()
    assert not hud.isVisible()

    # The worker may only resume after the question panel has actually closed.
    request = ClarifyRequest([
        {"question": "Tone?", "options": ["Formal", "Friendly", "Brief"]},
        {"question": "Audience?", "options": ["Team", "Client"]},
    ])
    controller._clarify_req = request
    controller._show_clarify(request)
    pump()
    card = panel(500)
    key(card, "2", 19)
    assert request.answers == ["Friendly"] and not request.done.is_set()
    click(110, 343, card)
    assert isinstance(card.firstResponder(), kit.NSTextView)
    key(card, "\x1b", 53)
    assert request.done.is_set() and request.state == "skipped"
    assert request.answers == ["Friendly"] and not card.isVisible()
    print("Themes, model editing, multi-select, undo, native controls, HUD and clarification passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="whisperflow-ui-") as home:
        # paths.py resolves the app support directory when imported.
        os.environ["HOME"] = home
        os.environ.pop("WHISPERFLOW_VLLM_API_KEY", None)
        os.environ.pop("WHISPERFLOW_QWEN_ASR_API_KEY", None)
        exercise()
