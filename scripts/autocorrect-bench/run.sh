#!/bin/sh
# Autocorrect test bench. Usage: run.sh <booted simulator id> [seed] [categories to list]
set -e
here=$(cd "$(dirname "$0")" && pwd); kb="$here/../../Keyboard"; out="$here/../../build/bench"
mkdir -p "$out"; cp "$kb"/Resources/*.txt "$out"
python3 -I "$here/make_cases.py" "$kb/Resources/words.txt" "$out/cases.tsv" "${2:-1}"
xcrun -sdk iphonesimulator swiftc -O -swift-version 5 -target arm64-apple-ios17.0-simulator -o "$out/bench" \
  "$here/main.swift" "$kb"/Autocorrect.swift "$kb"/WordModel.swift "$kb"/Predictor.swift "$kb"/Lexicon.swift \
  "$kb"/Settings.swift "$kb"/Theme.swift "$kb"/CustomTheme.swift "$kb"/SuggestionBar.swift "$kb"/Clipboard/PasteButton.swift $BENCH_EXTRA 2>&1 | grep -E "error" || true
# Remembered words from an earlier run would skew the results.
xcrun simctl spawn "$1" defaults delete bench >/dev/null 2>&1 || true
xcrun simctl spawn "$1" "$out/bench" "$out/cases.tsv" "$3"
