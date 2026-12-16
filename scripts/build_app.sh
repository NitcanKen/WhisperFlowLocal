#!/bin/bash
# Build a local, ad-hoc signed standalone WhisperFlow-Local.app with pyinstaller.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build_ui.sh
.venv/bin/python -m pip install pyinstaller
printf 'from whisperflow_local.app import main\nmain()\n' > build/studio_launcher.py
.venv/bin/pyinstaller \
  --windowed \
  --name "WhisperFlow-Local" \
  --osx-bundle-identifier com.whisperflow.local \
  --icon scripts/AppIcon.icns \
  --add-binary 'build/WhisperFlowUI.dylib:.' \
  --collect-all funasr \
  --collect-all modelscope \
  --hidden-import whisperflow_local \
  --paths . \
  build/studio_launcher.py

app=dist/WhisperFlow-Local.app
description="$(plutil -extract NSMicrophoneUsageDescription raw native/Info.plist)"
plutil -replace NSMicrophoneUsageDescription -string "$description" "$app/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion -string "14.0" "$app/Contents/Info.plist"
codesign --force -s - "$app"
echo "Built: $app (ad-hoc signed local build)"
