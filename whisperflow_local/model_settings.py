"""Narrow, write-only credential boundary for the two private model editors."""
import math
import os
from urllib.parse import urlsplit

import requests

from .config import DEFAULTS
from .inference import PRESETS

_PREFIX = {"llm": "vllm", "asr": "qwen_asr"}
_COMMON = ("url", "model", "connect_timeout", "total_timeout")
_EXTRA = {"llm": ("ttft_timeout", "max_tokens", "reasoning_effort", "preset",
                  "temperature", "top_p", "top_k"),
          "asr": ("fallback_threshold", "fallback_cooldown", "temperature")}


class SettingError(ValueError):
    """Stable localized error code. Never include the submitted value."""


def _key(kind, field):
    return field if field.startswith("fallback_") else f"{_PREFIX[kind]}_{field}"


def _environment(kind):
    return os.environ.get("WHISPERFLOW_" + _key(kind, "api_key").upper())


def _endpoint(raw):
    if not isinstance(raw, str):
        raise SettingError("url")
    url = raw.strip().rstrip("/")
    try:
        parts = urlsplit(url)
        if (parts.scheme not in ("http", "https") or not parts.hostname or parts.port == 0
                or parts.username is not None or any(c in url for c in "?#\\")
                or any(c.isspace() or not c.isprintable() for c in url)):
            raise ValueError
    except ValueError:
        raise SettingError("url") from None
    return url


def editor_snapshot(config, kind):
    """Only the editor that was opened receives its own base URL and key status."""
    def fields(get):
        result = {f: str(get(_key(kind, f))) for f in (*_COMMON, *_EXTRA[kind])}
        try:
            result["url"] = _endpoint(result["url"])
        except SettingError:
            result["url"] = ""
        return result
    source = "environment" if _environment(kind) else (
        "stored" if config.get(_key(kind, "api_key")) else "empty")
    return {"kind": kind, "values": fields(config.get), "defaults": fields(DEFAULTS.get),
            "credential": source}


def validated_settings(config, kind, fields, *, probe=False):
    """Validate the entire edit before it can affect a running router."""
    if kind not in _PREFIX or not isinstance(fields, dict):
        raise SettingError("invalid")
    url = _endpoint(fields.get("url"))
    model = fields.get("model", "")
    if not isinstance(model, str) or not model.isprintable() or (not probe and not model.strip()):
        raise SettingError("model")
    values = {"url": url, "model": model.strip()}
    for field in ("connect_timeout", "total_timeout", *_EXTRA[kind]):
        raw = fields.get(field)
        if (kind == "llm" and fields.get("preset") != "custom"
                and field in ("temperature", "top_p", "top_k")):
            # Hidden fields cannot block switching back to an automatic policy.
            raw = config.get(_key(kind, field))
        if field == "preset":
            if raw not in PRESETS:
                raise SettingError(field)
            values[field] = raw
            continue
        if field == "reasoning_effort":
            if raw not in ("none", ""):
                raise SettingError(field)
            values[field] = raw
            continue
        try:
            value = float(raw)
        except (TypeError, ValueError, OverflowError):
            raise SettingError(field) from None
        upper = {"temperature": 1 if kind == "asr" else 2, "top_p": 1, "top_k": 64}
        if (isinstance(raw, bool) or not math.isfinite(value) or value > upper.get(field, 2147483647)
                or value < 0 or (field == "top_p" and value < 0.01)
                or (value == 0 and field not in ("fallback_cooldown", "temperature", "top_k"))):
            raise SettingError(field)
        if field in ("max_tokens", "fallback_threshold", "top_k"):
            if not value.is_integer():
                raise SettingError(field)
            value = int(value)
        values[field] = value
    original = config.get(_key(kind, "url")).strip().rstrip("/")
    changed = url != original
    method = fields.get("keyAction", "keep")
    if _environment(kind):
        # Environment credentials cannot be silently redirected by a UI edit.
        if changed or method != "keep":
            raise SettingError("environment")
    elif method == "replace":
        token = fields.get("token")
        if not isinstance(token, str) or not token.strip() or not all(33 <= ord(c) < 127 for c in token.strip()):
            raise SettingError("token")
        values["api_key"] = token.strip()
    elif method == "remove":
        values["api_key"] = ""
    elif method != "keep" or (changed and config.get(_key(kind, "api_key"))):
        raise SettingError("keyChanged")
    return {_key(kind, f): v for f, v in values.items()}


def probe_options(config, kind, changes):
    def value(field):
        name = _key(kind, field)
        return changes.get(name, config.get(name))
    return (value("url"), value("model"), _environment(kind) or value("api_key"),
            min(value("connect_timeout"), 10))


def discover_models(url, model, token, timeout):
    """Read the server catalogue only. No audio, dictionary or text is sent."""
    headers = {"Accept": "application/json", "ngrok-skip-browser-warning": "1"}
    if token:
        headers["Authorization"] = "Bearer " + token
    try:
        with requests.get(url + "/models", headers=headers, timeout=(timeout, 8),
                          allow_redirects=False) as response:
            if response.status_code in (401, 403):
                return "unauthorized", []
            if response.status_code != 200:
                return "unavailable", []
            payload = response.json()
        rows = payload.get("data") if isinstance(payload, dict) else None
        if not isinstance(rows, list):
            return "catalog", []
        ids = sorted({row["id"] for row in rows if isinstance(row, dict)
                      and isinstance(row.get("id"), str) and row["id"].strip()
                      and row["id"].isprintable() and (not token or token not in row["id"])})
        if not ids:
            return "catalog", []
        return ("online" if not model or model in ids else "missing"), ids
    except requests.Timeout:
        return "timeout", []
    except (requests.RequestException, ValueError):
        return "unavailable", []
