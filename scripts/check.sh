#!/bin/bash
# Keep all local checks separate from personal preferences and transcripts.
set -euo pipefail
cd "$(dirname "$0")/.."

test_home="$(mktemp -d "${TMPDIR:-/tmp}/whisperflow-check.XXXXXXXX")"
trap 'rm -rf "$test_home"' EXIT
export HOME="$test_home"
unset WHISPERFLOW_VLLM_API_KEY WHISPERFLOW_QWEN_ASR_API_KEY

.venv/bin/python -m pytest -q tests/
.venv/bin/python -m whisperflow_local --selftest
