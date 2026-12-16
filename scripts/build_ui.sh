#!/bin/bash
# Leave the signed launcher in place. Swap in complete build products atomically.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
tmp="$(mktemp -d build/studio.XXXXXXXX)"
trap 'rm -rf "$tmp"' EXIT

needs_build() {
    local output="$1" file
    shift
    [[ -e "$output" ]] || return 0
    for file in "$0" "$@"; do
        if [[ "$file" -nt "$output" ]]; then return 0; fi
    done
    return 1
}

# The Python framework's stock executable identifies itself as Python in the
# Dock. Link the same interpreter with our own Info.plist for the visible app.
if needs_build build/WhisperFlow native/Info.plist native/StudioMain.c .venv/pyvenv.cfg .venv/bin/python; then
    libpython="$(.venv/bin/python - <<'PY'
import os, sys, sysconfig
if sysconfig.get_config_var("PYTHONFRAMEWORK"):
    print(os.path.join(sys.base_prefix, sysconfig.get_config_var("PYTHONFRAMEWORK")))
else:
    print(os.path.join(sysconfig.get_config_var("LIBDIR"), sysconfig.get_config_var("LDLIBRARY")))
PY
)"
    xcrun clang -O2 native/StudioMain.c "$libpython" -o "$tmp/WhisperFlow" \
        -Wl,-sectcreate,__TEXT,__info_plist,native/Info.plist
    mv -f "$tmp/WhisperFlow" build/WhisperFlow
fi

if needs_build build/WhisperFlowUI.dylib native/*.swift; then
    xcrun swiftc -swift-version 5 -target arm64-apple-macos14.0 -O -whole-module-optimization \
        -module-name WhisperFlowUI -emit-library native/*.swift -o "$tmp/WhisperFlowUI.dylib"
    mv -f "$tmp/WhisperFlowUI.dylib" build/WhisperFlowUI.dylib
fi
