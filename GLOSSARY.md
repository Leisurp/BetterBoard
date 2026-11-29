# Glossary

Names used in BetterBoard's code and docs. Keep them consistent.

**Typing session** (`TypingSession`): everything that happens to the text as you
type: the mirror, undo/redo, autocorrection and undoing it, the automatic space,
double-space full stop, the auto-capital decision and the suggestion slots. Key
presses go in; edits come out through the text field. Knows nothing about views,
panels or the Shift key.

**Text field** (`TextField`): the text box the keyboard types into, as the typing
session sees it. On the iPhone it's `ProxyTextField` (iOS's `textDocumentProxy`);
in tests it's an in-memory text box (`scripts/typing-tests`).

**Mirror**: the typing session's own copy of the text before the cursor. The app's
copy lags behind fast typing, so the mirror is trusted mid-typing and re-read from
the app after a pause (`resync`).

**Correction**: an autocorrection the keyboard made: what you typed, what it became,
the boundary typed after it (space, ".", Return) and the other candidates. The last
one can be undone with Delete or from the bar; undone words are never corrected again.

**Automatic space**: the space the keyboard adds after a picked suggestion. A
punctuation mark typed next replaces it ("word." not "word ."); a space typed next
is ignored.

**Handoff**: data the BetterBoard app passes to the keyboard over the clipboard
under private types (custom theme, shortcuts, Giphy key), because a free Apple ID
has no shared storage between them.

**Paste button**: the "📋 Paste" chip shown after something is copied. The keyboard
only notices that something was copied (silent) and reads it when you tap.
