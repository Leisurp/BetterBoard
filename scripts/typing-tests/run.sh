#!/bin/sh
# Typing session tests, run in the iOS Simulator. Usage: run.sh <booted simulator id>
set -e
here=$(cd "$(dirname "$0")" && pwd); kb="$here/../../Keyboard"; out="$here/../../build/typing-tests"
mkdir -p "$out"; cp "$kb"/Resources/*.txt "$out"
xcrun -sdk iphonesimulator swiftc -O -swift-version 5 -target arm64-apple-ios17.0-simulator -o "$out/tests" \
  "$here/main.swift" "$kb"/TypingSession.swift "$kb"/Autocorrect.swift "$kb"/WordModel.swift "$kb"/Predictor.swift \
  "$kb"/Lexicon.swift "$kb"/Settings.swift "$kb"/Theme.swift "$kb"/CustomTheme.swift "$kb"/SuggestionBar.swift \
  "$kb"/Clipboard/PasteButton.swift "$kb"/Shortcuts.swift
xcrun simctl spawn "$1" "$out/tests"
