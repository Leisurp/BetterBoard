# BetterBoard — Plan

An iOS keyboard that looks like Apple's default keyboard, with Gboard's best
features on top: **hold for symbols**, touch-aware autocorrect, next-word
predictions, GIFs, clipboard history, an emoji panel and themes.

v1 (hold-for-symbols, autocorrect, settings) is done. Everything since has
been adding Gboard features one at a time. This file describes what's built
now and what's left.

## Target
- iPhone 17 Pro Max, iOS 27 (portrait first, landscape scales proportionally)
- Minimum deployment target: iOS 17.0
- Visual style: match Apple's iOS 27 keyboard (light + dark)

## Build & install
Development moved from Windows to a Mac (Nov 2026). Both ways still work.

**On the Mac (now the main way)**
1. `brew install xcodegen` (once), then `xcodegen generate` in the repo
   (`BetterBoard.xcodeproj` is generated and not committed).
2. Open `BetterBoard.xcodeproj` in Xcode, or build from the terminal:
   ```
   xcodebuild -project BetterBoard.xcodeproj -scheme BetterBoard \
     -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
     -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
   ```
3. Try it in the iOS Simulator, or install on the iPhone from Xcode with a
   free Apple ID (re-install every 7 days).

**Through GitHub Actions (the original Windows way)**
1. Every push to `main` runs `.github/workflows/build.yml` on a macOS runner:
   XcodeGen → unsigned `iphoneos` build → `BetterBoard.ipa` artifact.
   The build fails if the app or keyboard binary is missing.
2. `scripts/get-ipa.ps1` (Windows) downloads the latest `.ipa` into `build/`.
3. Install with **Sideloadly** using a free Apple ID.

Free Apple ID limits: 7-day expiry, max 3 sideloaded apps, 10 App IDs/week
→ keep the bundle IDs (`com.leisurp.betterboard`, `.keyboard`) fixed.

## Dependencies
- **No third-party code.** Apple frameworks only: UIKit (keyboard), SwiftUI
  (container app), `UITextChecker`, `UILexicon`, AVFoundation (key clicks).
- Third-party **data** only: word frequencies, sentence statistics and emoji
  keywords (see [THIRD_PARTY.md](THIRD_PARTY.md)). Rebuilt with the Python
  scripts in `scripts/`.
- GIFs come from the **Giphy API**, using the user's own free key.

## Architecture decisions
1. **Two targets:** container app (setup guides, test field, theme editor,
   shortcuts editor) and keyboard extension (all the typing logic).
2. **Full Access is requested** (`RequestsOpenAccess = true`) but optional.
   Without it, typing, autocorrect, predictions and the emoji panel all work.
   With it: key sounds, vibration, GIFs, clipboard history, copy/paste in the
   edit panel, and receiving themes/shortcuts from the app.
3. **Settings live inside the keyboard** (⚙ in the top bar opens a settings
   panel in place of the keys), stored in the extension's own `UserDefaults`.
4. **No App Groups (free Apple ID), so the app talks to the keyboard over the
   clipboard.** The app puts data on the clipboard under private pasteboard
   types; the keyboard checks every second while on screen, saves it and
   clears the clipboard. Used for:
   - the Giphy key (`com.leisurp.betterboard.giphy-key`)
   - custom themes (`com.leisurp.betterboard.theme` + `.theme-image`)
   - shortcuts & personal info (`com.leisurp.betterboard.shortcuts`)
5. **One custom `KeyboardView`** draws keys and handles raw touches
   (no UIButtons / gesture recognisers). Gaps between keys hit the nearest key,
   and the keyboard asks iOS to defer edge gestures so edge taps aren't lost.
6. **Typing session.** All text logic lives in `TypingSession`, which reaches the
   app only through the `TextField` seam (iOS's proxy on the phone, an in-memory
   text box in `scripts/typing-tests`). See [GLOSSARY.md](GLOSSARY.md).
7. **Local text mirror.** The host app's text lags behind during fast typing,
   so the keyboard keeps its own copy of the text before the cursor and only
   re-reads the host's copy after a 0.6 s pause. This fixed missed keys.
8. **Key press state machine:**
   - Touch down → popup shows letter, start hold timer.
   - Timer fires (default **300 ms**) → popup shows the symbol, then accents /
     extra choices; slide along the row to pick one.
   - Touch up → type whatever the popup shows.
   - New touch while one is held → commit the held key immediately.
9. **Top bar (Gboard style):** one button opens the toolbar
   (⚙ settings · GIF · clipboard · edit · emoji); otherwise the bar shows three
   suggestions. Typing closes the toolbar. Also gives the top-row popups room
   to draw (extensions can't draw above their own bounds).
10. **Theme** in one file (`Theme.swift`); light/dark follows the host app.

## Features (built)

### Keys & layout
- Apple-style letters, 123 and #+= pages; comma key next to 123 (Gboard).
- **Hold for symbols** with small corner hints. Top row can show **1–0**
  instead (on by default), with the symbol as a second hold choice.
- **Hold for accents** (à é ñ ß…), more punctuation on `.`, currencies on `$`.
- Field-aware layouts: `/` and `.com` (hold for `.com.au`, `.net`…) in web
  address boxes, `@` in email boxes, a 3×4 **number pad** for number,
  phone and decimal fields.
- Shift: tap = one capital, double-tap = caps lock, hold + type.
- Backspace: repeats on hold; **slide left to delete whole words**, slide
  back to restore them.
- **Space-bar slide** moves the cursor.
- Emoji key opens BetterBoard's emoji panel (or Apple's emoji keyboard).
- Optional number row, Short / Normal / Tall height.

### Typing
- **Autocorrect** (`Autocorrect.swift`, `WordModel.swift`): ranks words by
  *where each key was touched*, word frequency (~46k words), the previous word,
  sound-alike spellings and Apple's own guesses (`UITextChecker`, `en_AU`).
  - Splits joined words ("thankyou", "goodbmorning" → "good morning").
  - Capitalises days, places, names and brands; fixes US spellings and
    contractions ("dont" → "don't"). Lists are in `Lexicon.swift`.
  - Leaves alone: dictionary words (unless the evidence is strong), slang,
    likely names, emails, web addresses, hashtags, mid-word edits.
- **Undoing a correction:** straight after one, the bar offers what you typed
  (in quotes) and other candidates, keeping the space or "." that followed.
  Backspace also undoes it, and so does backspacing to a word corrected earlier.
  An undone word is learned and never auto-corrected again (until it's forgotten
  in Learned & removed words). Contacts / text replacements are never corrected.
- Punctuation after a picked suggestion replaces the automatic space; a space
  typed after one is ignored.
- **Next-word predictions** and multi-word **phrase suggestions**
  (`Predictor.swift`, `bigrams.txt`, `phrases.txt`).
- **Emoji suggestions** for words ("cow" → 🐄).
- Hold a suggestion to stop it being suggested; learned & removed words list.
- Offensive words blocked from suggestions (setting).
- Auto-capitalisation, double-space full stop, optional auto-space after
  punctuation.
- **Undo / redo** of what the keyboard typed (cleared when the cursor moves).

### Panels
- **GIFs** (Giphy): trending, categories, search. A picked GIF is copied to
  the clipboard for pasting, as Gboard on iPhone does.
- **Clipboard history:** up to 30 unpinned items plus pinned ones; skips
  password-manager copies; optional delete after 1 hour.
  - By default the keyboard only *notices* a new copy (the clipboard's change
    counter, which iOS allows silently) and shows a "📋 Paste" button. The text
    is read only when you tap it, so iOS's "Allow Paste?" never pops up out of
    the blue. What you paste this way goes into the history.
  - "Save everything I copy automatically" (settings) reads every copy for a
    full history and a text preview. Only sensible after choosing Allow in
    Settings › Apps › BetterBoard › Paste from Other Apps.
  - Apple's no-prompt paste button (`UIPasteControl`) draws blank and does
    nothing inside a keyboard (iOS 27.2), so it's off (`PasteButton.useSystemButton`).
- **Emoji panel** with categories, recents and keyword search.
- **Edit panel:** arrows, word / line jumps, copy / cut / paste,
  delete, undo / redo.
- **Settings panel** (see below) and a learned / removed words panel.

### Look & feel
- Themes: Default, Light, Dark, Black, Ocean, Forest, Sunset, Lavender, Rose,
  Mint, and **Custom** (made in the app: your own photo, key, outline, letter
  and background colours; see-through keys over the photo).
- Key borders on/off; "reset to the standard look".
- Key click sound and vibration with volume / strength sliders (iPhone's own
  key sounds; need Full Access).

### Shortcuts & personal info
Saved in the app: email, phone, address and custom shortcuts
("addr" → your address). Offered in the middle of the suggestion bar; saved
emails show up straight away in email boxes.

## Symbol map (US `$` on D)
```
Q% W\ E| R= T[ Y] U< I> O{ P}     (or 1–0 with "Numbers on top row")
 A@ S# D$ F_ G& H- J+ K( L)
    Z* X" C' V: B; N! M?
```

## Settings
| Group     | Setting                                   | Default |
|-----------|-------------------------------------------|---------|
| Keys      | Hold for symbols                          | On      |
|           | Hold delay (100–1000 ms)                  | 300 ms  |
|           | Show symbol hints                         | On      |
|           | Numbers on top row (hold q–p)             | On      |
|           | Pop-up on key press                       | On      |
|           | Number row                                | Off     |
|           | Keyboard height (Short/Normal/Tall)       | Normal  |
|           | Sound on key press + volume               | Off     |
|           | Vibrate on key press + strength           | Off     |
|           | Emoji key opens BetterBoard emoji         | On      |
| Theme     | Theme picker (incl. Custom)               | Default |
|           | Key borders                               | On      |
| Typing    | Auto-correction                           | On      |
|           | Show suggestions                          | On      |
|           | Next-word suggestions                     | On      |
|           | Phrase suggestions                        | On      |
|           | Emoji suggestions                         | On      |
|           | Suggest copied text                       | On      |
|           | Block offensive words                     | On      |
|           | Learn new words                           | On      |
|           | Auto-capitalisation                       | On      |
|           | Double-space full stop                    | On      |
|           | Auto-space after punctuation              | Off     |
|           | Double-tap Shift for caps lock            | On      |
| Clipboard | Delete items after 1 hour                 | Off     |
| Words     | Learned & removed words                   | —       |
| Other     | Reset learned words                       | —       |

## Project layout
```
BetterBoard/
  project.yml                      XcodeGen config
  .github/workflows/build.yml      CI → BetterBoard.ipa
  App/
    BetterBoardApp.swift           setup screen, test field, GIF + clipboard guides
    ThemeEditorView.swift          custom theme editor (photo, colours)
    ShortcutsView.swift            shortcuts & personal info editor
  Keyboard/
    KeyboardViewController.swift   entry point: views, panels, Shift, suggestion bar
    TypingSession.swift            what happens to the text: mirror, undo, corrections,
                                   automatic space, capitals, suggestion slots
    KeyboardView.swift             key layout, touches, hold timer, slides
    KeyView.swift                  one key
    KeyPopup.swift                 popup balloon + accent choices
    Layout.swift                   rows, symbol map, accents, field layouts
    Theme.swift / CustomTheme.swift  built-in themes / theme from the app
    SuggestionBar.swift            top bar: toolbar + three suggestions
    Autocorrect.swift              decides corrections and suggestions
    WordModel.swift                touch + frequency word ranking
    Predictor.swift                next words, phrases, emoji for words
    Lexicon.swift                  contractions, blocked words
    Settings.swift / SettingsPanel.swift  settings model / in-keyboard panel
    WordsPanel.swift               learned & removed words
    EditPanel.swift                cursor / copy / paste / undo panel
    KeyFeedback.swift              click sound + vibration
    Shortcuts.swift                shortcuts from the app
    Clipboard/                     clipboard history store + panel
    Emoji/                         emoji panel, search strip, recents
    Gif/                           Giphy client + panel
    Resources/                     words, bigrams, phrases, emoji data
  Support/                         Info.plists (app + keyboard)
  scripts/
    build_data.py                  words.txt + bigrams.txt
    build_phrases.py               phrases.txt
    build_emoji_list.py            emoji_list.txt
    typing-tests/                  typing session tests (run.sh, in the Simulator)
    autocorrect-bench/             accuracy + speed test (run.sh); apple.swift runs macOS's autocorrect on the same cases
    get-ipa.ps1                    (Windows) download latest .ipa
```

## Not done yet / ideas
- Swipe (glide) typing
- More languages (English only now)
- Proper landscape layout (currently scaled portrait)
- Replace deprecated `contentEdgeInsets` in `SuggestionBar.swift`
- Context beyond one previous word (the next-word data keeps 6 options per word)
