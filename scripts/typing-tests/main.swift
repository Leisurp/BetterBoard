import UIKit

// Typing session tests: key presses go in through TypingSession's interface, and
// the in-memory text box shows what the app would end up with. Run with run.sh.

/// The second adapter at the TextField seam: a text box that lives in memory.
final class MemoryTextField: TextField {
    var before: String
    var after: String
    var keyboardType: UIKeyboardType? = .default
    var autocorrectionType: UITextAutocorrectionType? = .default
    var autocapitalizationType: UITextAutocapitalizationType? = .sentences
    var selectedText: String? = nil

    init(_ before: String = "", after: String = "") {
        self.before = before
        self.after = after
    }

    var textBeforeCursor: String? { before }
    var textAfterCursor: String? { after }
    var text: String { before + after }
    func insertText(_ text: String) { before += text }
    func deleteBackward() {
        if let selected = selectedText, !selected.isEmpty {
            selectedText = nil
        } else if !before.isEmpty {
            before.removeLast()
        }
    }
    func adjustTextPosition(byCharacterOffset offset: Int) {
        var b = Array(before.utf16), a = Array(after.utf16)
        if offset < 0 {
            let n = min(-offset, b.count)
            a.insert(contentsOf: b.suffix(n), at: 0); b.removeLast(n)
        } else {
            let n = min(offset, a.count)
            b.append(contentsOf: a.prefix(n)); a.removeFirst(n)
        }
        before = String(utf16CodeUnits: b, count: b.count)
        after = String(utf16CodeUnits: a, count: a.count)
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0, passed = 0

/// A fresh session (and fresh learned words) for each test.
func session(_ field: MemoryTextField = MemoryTextField()) -> TypingSession {
    UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
    let auto = Autocorrector()
    while !(auto.model.isReady && auto.predictor.isReady) { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    let s = TypingSession(field: field, autocorrector: auto, now: { 0 })
    s.resync()
    return s
}

extension TypingSession {
    /// Types letters and punctuation; " " is the space bar, "\n" Return, "⌫" Delete.
    func keys(_ keys: String) {
        for ch in keys {
            switch ch {
            case " ": space()
            case "\n": newline()
            case "⌫": backspace(wholeWord: false)
            default: type(String(ch), touch: .zero, capsLocked: false)
            }
        }
    }
    func slot(_ i: Int) -> Suggestion? {
        suggestions(capitalise: false, predictNext: true, emailField: false)[i]
    }
}

func check(_ name: String, _ got: @autoclosure () -> String, _ want: String) {
    let value = got()
    if value == want { passed += 1 } else { failures += 1; print("FAIL \(name): got \(value.debugDescription), want \(want.debugDescription)") }
}
func check(_ name: String, _ ok: @autoclosure () -> Bool) {
    if ok() { passed += 1 } else { failures += 1; print("FAIL \(name)") }
}

// MARK: - Autocorrect and undoing it

do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("Teh.")
    check("misspelling before a full stop is corrected", f.text, "The.")
    check("bar offers what was typed, in the middle", s.slot(1)?.text == "Teh" && s.slot(1)?.replacesCorrection == true)
    s.pick(s.slot(1)!)
    check("picking what was typed keeps the full stop", f.text, "Teh.")
    s.keys(" Teh.")
    check("an undone correction isn't made again", f.text, "Teh. Teh.")
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("wrold.")
    check("corrected", f.text, "world.")
    s.keys("⌫")
    check("backspace straight after a correction restores what was typed", f.text, "wrold")
    s.keys(".")
    check("and it stays put when the full stop is retyped", f.text, "wrold.")
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("teh\n")
    check("corrected before Return", f.text, "the\n")
    check("no swap offered after Return (it may have sent a message)", !s.isOfferingCorrectionChoices)
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("teh a ")
    s.keys("⌫⌫⌫")
    check("backspaced onto an earlier correction", f.text, "the")
    check("bar offers the original again", s.slot(0)?.text == "teh" && s.slot(0)?.restoresOriginal == true)
    s.pick(s.slot(0)!)
    check("picking it restores what was typed", f.text, "teh ")
}

// MARK: - Picked suggestions and the automatic space

do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("helo")
    s.pick(Suggestion(text: "helo", isTypedWord: true))
    check("picking a word adds a space", f.text, "helo ")
    s.keys(".")
    check("a full stop replaces that space", f.text, "helo.")
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("an")
    s.pick(Suggestion(text: "and"))
    s.keys("...")
    check("an ellipsis after a picked word", f.text, "and...")
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("an")
    s.pick(Suggestion(text: "and"))
    s.keys(" ")
    check("a habitual space after a picked word is ignored", f.text, "and ")
    s.keys("so")
    check("and typing carries on normally", f.text, "and so")
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("yes  ")
    check("double space makes a full stop", f.text, "yes. ")
}

// MARK: - Leaving things alone

do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("me@wiht ")
    check("emails aren't corrected", f.text, "me@wiht ")
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("a-wiht ")
    check("hyphenated words still are", f.text, "a-with ")
}
do {
    let f = MemoryTextField("Wih", after: "ta"); let s = session(f)
    s.keys(".")
    check("typing in the middle of a word doesn't correct it", f.text, "Wih.ta")
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("inthe ")
    check("joined words are split", f.text, "in the ")
}

// MARK: - Undo, deleting and the cursor

do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("hello there")
    check("undo removes the last word", s.undo() ? f.text : "(nothing)", "hello ")
    check("redo puts it back", s.redo() ? f.text : "(nothing)", "hello there")
}
do {
    let f = MemoryTextField(); let s = session(f)
    s.keys("one two three")
    s.deleteWords(2)
    check("sliding from Delete removes words", f.text, "one ")
    s.deleteWords(1)
    check("sliding back restores them", f.text, "one two ")
    s.endDeleteSlide()
}
do {
    let f = MemoryTextField("see you later"); let s = session(f)
    s.jump(.wordLeft)
    check("word left", f.before, "see you ")
    s.jump(.lineStart)
    check("line start", f.before, "")
    s.jump(.lineEnd)
    check("line end", f.before, "see you later")
}

// MARK: - Capitals

do {
    let f = MemoryTextField(); let s = session(f)
    check("capital at the start", s.shouldCapitalise)
    s.keys("Hi there")
    check("no capital mid-sentence", !s.shouldCapitalise)
    s.keys(". ")
    check("capital after a full stop", s.shouldCapitalise)
    f.autocapitalizationType = UITextAutocapitalizationType.none
    f.keyboardType = .emailAddress
    check("email boxes don't capitalise", !s.shouldCapitalise)
}

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
