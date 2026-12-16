"""Human-readable hotkey names shared with the native shortcut recorder."""

_MOD_SYMBOL = {"cmd": "⌘", "ctrl": "⌃", "alt": "⌥", "shift": "⇧"}
_KEY_LABEL = {
    "alt": "⌥ Option", "alt_l": "Left ⌥ Option", "alt_r": "Right ⌥ Option",
    "alt_gr": "⌥ AltGr",
    "cmd": "⌘ Command", "cmd_l": "Left ⌘ Command", "cmd_r": "Right ⌘ Command",
    "ctrl": "⌃ Control", "ctrl_l": "Left ⌃ Control", "ctrl_r": "Right ⌃ Control",
    "shift": "⇧ Shift", "shift_l": "Left ⇧ Shift", "shift_r": "Right ⇧ Shift",
    "space": "Space", "tab": "⇥ Tab", "caps_lock": "⇪ Caps Lock",
    "enter": "⏎ Return", "backspace": "⌫ Delete",
}


# ---------------------------------------------------------- pure helpers

def pretty_key(name: str) -> str:
    """Config key name -> human label ('alt_r' -> 'Right ⌥ Option')."""
    if name in _KEY_LABEL:
        return _KEY_LABEL[name]
    return name.upper() if len(name) == 1 else name.upper().replace("_", " ")


def pretty_combo(combo: str) -> str:
    """Combo text -> compact symbols ('<cmd>+<shift>+d' -> '⌘⇧D').

    A held combo's trigger may itself be a named key ('<shift>+<alt_r>'), so
    non-modifier tokens go through pretty_key rather than a bare .upper(),
    which would render 'ALT_R'.
    """
    out = []
    for token in (combo or "").split("+"):
        token = token.strip()
        if not token:
            continue
        inner = token[1:-1] if token.startswith("<") and token.endswith(">") else token
        out.append(_MOD_SYMBOL[inner] if inner in _MOD_SYMBOL else pretty_key(inner))
    return "".join(out)
