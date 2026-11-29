import UIKit

/// The text box the keyboard types into. The Typing session reaches the host app
/// only through this, so it runs the same against the iPhone (`ProxyTextField`)
/// and against an in-memory text box in tests.
protocol TextField: AnyObject {
    var textBeforeCursor: String? { get }
    var textAfterCursor: String? { get }
    var selectedText: String? { get }
    var keyboardType: UIKeyboardType? { get }
    var autocorrectionType: UITextAutocorrectionType? { get }
    var autocapitalizationType: UITextAutocapitalizationType? { get }
    func insertText(_ text: String)
    /// Deletes one character, or the selection if there is one.
    func deleteBackward()
    func adjustTextPosition(byCharacterOffset offset: Int)
}

/// The iPhone's text box, as iOS hands it to a keyboard.
final class ProxyTextField: TextField {
    private let proxy: () -> UITextDocumentProxy

    init(_ proxy: @escaping () -> UITextDocumentProxy) {
        self.proxy = proxy
    }

    var textBeforeCursor: String? { proxy().documentContextBeforeInput }
    var textAfterCursor: String? { proxy().documentContextAfterInput }
    var selectedText: String? { proxy().selectedText }
    var keyboardType: UIKeyboardType? { proxy().keyboardType }
    var autocorrectionType: UITextAutocorrectionType? { proxy().autocorrectionType }
    var autocapitalizationType: UITextAutocapitalizationType? { proxy().autocapitalizationType }
    func insertText(_ text: String) { proxy().insertText(text) }
    func deleteBackward() { proxy().deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) { proxy().adjustTextPosition(byCharacterOffset: offset) }
}

/// Where the edit panel's arrows move the cursor.
enum CursorJump {
    case left, right, wordLeft, wordRight, lineStart, lineEnd
}

/// Everything that happens to the text as you type: the local copy of the text,
/// undo/redo, autocorrection and undoing it, the automatic space after a picked
/// suggestion, double-space full stop, whether the next letter should be a capital,
/// and what the suggestion bar should offer.
///
/// Key presses go in; edits come out through the `TextField`. It knows nothing
/// about views, panels or the Shift key's state, which the controller keeps.
final class TypingSession {
    private let field: TextField
    private let autocorrector: Autocorrector
    private let settings: KeyboardSettings
    private let now: () -> CFTimeInterval

    init(field: TextField, autocorrector: Autocorrector, settings: KeyboardSettings = .shared,
         now: @escaping () -> CFTimeInterval = CACurrentMediaTime) {
        self.field = field
        self.autocorrector = autocorrector
        self.settings = settings
        self.now = now
    }

    // MARK: - Interface: what's typed

    /// The text before the cursor, as the keyboard last left it.
    var text: String { mirror }

    /// Types a character (or a short string like ".com"). `touch` is where a letter
    /// key was touched relative to its centre, for autocorrect.
    func type(_ typed: String, touch: CGPoint?, capsLocked: Bool) {
        resyncIfIdle()
        lastKeyWasSpace = false
        lastCorrection = nil
        wentBack = false
        var text = typed
        let isLetter = text.count == 1 && (text.first?.isLetter ?? false)
        let isApostrophe = text == "'" || text == "\u{2019}"

        // Punctuation straight after a picked suggestion replaces the space the
        // keyboard added. No space goes after it, so "...", "?!" and "google.com" work.
        if spaceIsAutomatic, mirror.hasSuffix(" "), Self.attachingPunctuation.contains(text) {
            deleteBackward()
            insert(text)
            wordOffsets.removeAll()
            return
        }
        // Auto-space after punctuation: "Hi.how" becomes "Hi. How".
        if isLetter, settings.autoSpace, fieldAllowsCorrection, let last = mirror.last,
           [".", ",", "!", "?", ":", ";"].contains(last),
           let beforeLast = mirror.dropLast().last, beforeLast.isLetter || beforeLast == ")" {
            insert(" ")
            if settings.autocap, [".", "!", "?"].contains(last), !capsLocked {
                text = text.uppercased()
            }
        }
        if isLetter {
            if currentWord().isEmpty { wordOffsets.removeAll() }
            insert(text)
            wordOffsets.append(touch ?? .zero)
        } else if isApostrophe {
            insert(text)
        } else {
            if [".", ",", "!", "?", ";", ":", ")", "\""].contains(text) {
                applyAutocorrect(boundary: text)
            }
            insert(text)
            wordOffsets.removeAll()
        }
    }

    /// The space bar. Returns false when it typed nothing (a picked suggestion already
    /// added the space) or turned a double space into ". ".
    @discardableResult
    func space() -> Bool {
        resyncIfIdle()
        wentBack = false
        // Picking a suggestion already typed the space.
        if spaceIsAutomatic, mirror.hasSuffix(" ") {
            spaceIsAutomatic = false
            lastKeyWasSpace = true
            return false
        }
        // Double-space full stop.
        if settings.doubleSpacePeriod, lastKeyWasSpace, mirror.hasSuffix(" "),
           let previous = mirror.dropLast().last, previous.isLetter || previous.isNumber {
            deleteBackward()
            insert(". ")
            lastKeyWasSpace = false
            lastCorrection = nil
            return false
        }
        lastCorrection = nil
        applyAutocorrect(boundary: " ")
        insert(" ")
        wordOffsets.removeAll()
        lastKeyWasSpace = true
        return true
    }

    /// The Return key.
    func newline() {
        resyncIfIdle()
        lastKeyWasSpace = false
        lastCorrection = nil
        wentBack = false
        applyAutocorrect(boundary: "\n")
        insert("\n")
        wordOffsets.removeAll()
    }

    /// Delete key. Straight after an autocorrection it restores what you typed instead.
    func backspace(wholeWord: Bool) {
        resyncIfIdle()
        lastKeyWasSpace = false
        wentBack = true

        if !wholeWord, let correction = validLastCorrection() {
            deleteBackward(correction.corrected.count + correction.boundary.count)
            insert(correction.original)
            wordOffsets.removeAll()
            // Gboard-style: undoing a correction teaches the keyboard your word,
            // and it won't be corrected again when you retype the space or ".".
            keepOriginal(correction)
            lastCorrection = nil
            return
        }
        lastCorrection = nil

        if wholeWord, !mirror.isEmpty {
            deleteBackward(lastWordLength())
            wordOffsets.removeAll()
        } else {
            if mirror.last?.isLetter == true, !wordOffsets.isEmpty {
                wordOffsets.removeLast()
            }
            deleteBackward()
        }
    }

    /// Slide left from Delete: `count` words in total should now be gone since the
    /// slide began (sliding back lowers it and restores them).
    func deleteWords(_ count: Int) {
        if swipeDeleted.isEmpty { resyncIfIdle() }
        lastKeyWasSpace = false
        lastCorrection = nil
        wordOffsets.removeAll()
        while swipeDeleted.count < count, !mirror.isEmpty {
            let length = lastWordLength()
            swipeDeleted.append(String(mirror.suffix(length)))
            deleteBackward(length)
        }
        while swipeDeleted.count > count, let restored = swipeDeleted.popLast() {
            insert(restored)
        }
    }

    func endDeleteSlide() {
        swipeDeleted.removeAll()
    }

    /// A suggestion from the bar.
    func pick(_ suggestion: Suggestion) {
        resyncIfIdle()

        // Swapping an autocorrection: keep the space / "." / "," that was typed after it.
        if suggestion.replacesCorrection {
            guard let correction = validLastCorrection() else {
                lastCorrection = nil
                return
            }
            deleteBackward(correction.corrected.count + correction.boundary.count)
            insert(suggestion.text + correction.boundary)
            if suggestion.text == correction.original { keepOriginal(correction) }
            wordOffsets.removeAll()
            lastCorrection = nil
            lastKeyWasSpace = false
            return
        }

        if suggestion.restoresOriginal, let past = correctionAtCursor() { keepOriginal(past) }
        wentBack = false
        let word = currentWord()
        if suggestion.isTypedWord {
            // Kept in spite of a correction: don't try to correct it next time either.
            if analysis()?.correction != nil { autocorrector.rejectCorrection(of: word) }
            autocorrector.learn(learnableForm(word, startsSentence: previousWord() == Predictor.sentenceStart))
        } else {
            // Words and emoji replace what's being typed (Gboard); predictions and
            // emoji offered after a space are simply added.
            deleteBackward(suggestion.replaceCount ?? word.count)
            insert(suggestion.text)
        }
        if suggestion.addsSpace {
            insert(" ")
            spaceIsAutomatic = true
        }
        wordOffsets.removeAll()
        lastKeyWasSpace = suggestion.addsSpace
        lastCorrection = nil
    }

    /// Text from elsewhere: an emoji, a clipboard item, something pasted.
    func insertText(_ text: String) {
        resyncIfIdle()
        lastCorrection = nil
        lastKeyWasSpace = false
        wentBack = false
        insert(text)
        wordOffsets.removeAll()
    }

    /// The selection was cut (the app removes it).
    func deleteSelection() {
        forgetMomentaryState()
        field.deleteBackward()
        clearEditHistory()
        lastEditTime = 0
    }

    // MARK: - Interface: the cursor

    /// Space-bar slide: moves by whole characters.
    func moveCursor(by characters: Int) {
        forgetMomentaryState()
        clearEditHistory()
        for _ in 0..<abs(characters) {
            if characters < 0 {
                guard let ch = (field.textBeforeCursor ?? "").last else { break }
                field.adjustTextPosition(byCharacterOffset: -ch.utf16.count)
            } else {
                guard let ch = (field.textAfterCursor ?? "").first else { break }
                field.adjustTextPosition(byCharacterOffset: ch.utf16.count)
            }
        }
        // The text before the cursor is different now: re-read it once things settle.
        lastEditTime = 0
    }

    /// The edit panel's arrows.
    func jump(_ jump: CursorJump) {
        let before = field.textBeforeCursor ?? ""
        let after = field.textAfterCursor ?? ""
        switch jump {
        case .left: moveCursor(by: -1)
        case .right: moveCursor(by: 1)
        case .wordLeft: moveCursor(utf16: -Self.wordSpan(before.reversed()))
        case .wordRight: moveCursor(utf16: Self.wordSpan(Array(after)))
        case .lineStart:
            moveCursor(utf16: -(before.split(separator: "\n", omittingEmptySubsequences: false).last ?? "").utf16.count)
        case .lineEnd:
            moveCursor(utf16: (after.split(separator: "\n", omittingEmptySubsequences: false).first ?? "").utf16.count)
        }
    }

    /// A space-bar slide finished.
    func endCursorSlide() {
        resync()
        lastEditTime = 0
        wentBack = true
    }

    // MARK: - Interface: undo

    /// Returns false if there was nothing to undo.
    func undo() -> Bool {
        forgetMomentaryState()
        guard let op = undoStack.popLast() else { return false }
        recordingEdits = false
        switch op {
        case .insert(let text): deleteBackward(text.count)
        case .delete(let text): insert(text)
        }
        recordingEdits = true
        redoStack.append(op)
        return true
    }

    func redo() -> Bool {
        forgetMomentaryState()
        guard let op = redoStack.popLast() else { return false }
        recordingEdits = false
        switch op {
        case .insert(let text): insert(text)
        case .delete(let text): deleteBackward(text.count)
        }
        recordingEdits = true
        undoStack.append(op)
        return true
    }

    // MARK: - Interface: keeping up with the app

    /// The app says its text or selection changed. Mid-typing this fires for the
    /// keyboard's own edits too, so the app's text is only trusted after a pause.
    func textMayHaveChanged() {
        resyncIfIdle()
    }

    /// Re-reads the app's text now.
    func resync() {
        let fresh = String((field.textBeforeCursor ?? "").suffix(mirrorLimit))
        guard fresh != mirror else { return }
        // Apps may give back less text than we keep, so only a real difference
        // (cursor moved, text changed by the app) wipes the undo history.
        if !(mirror.hasSuffix(fresh) || fresh.hasSuffix(mirror)) {
            clearEditHistory()
            spaceIsAutomatic = false
        }
        mirror = fresh
        wordOffsets.removeAll() // cursor moved or text changed: touch history no longer applies
    }

    /// Learned or removed words changed elsewhere (the Words panel).
    func wordsChanged() {
        cachedAnalysis = nil
    }

    // MARK: - Interface: what the keyboard should show

    /// Whether the next letter should be a capital (auto-capitalisation).
    var shouldCapitalise: Bool {
        var capType = field.autocapitalizationType ?? .sentences
        // Some text fields report "none" to third-party keyboards even though Apple's
        // keyboard capitalises there. Only honour "none" for fields that really
        // shouldn't capitalise (web addresses, emails, fields without autocorrect).
        if capType == .none, field.autocorrectionType != .no {
            switch field.keyboardType ?? .default {
            case .URL, .emailAddress, .webSearch, .twitter: break
            default: capType = .sentences
            }
        }
        switch capType {
        case .none: return false
        case .allCharacters: return true
        case .words: return mirror.isEmpty || (mirror.last?.isWhitespace ?? true)
        case .sentences: return Self.isSentenceStart(mirror)
        @unknown default: return Self.isSentenceStart(mirror)
        }
    }

    /// The cursor is at the start of a word (nothing or a space before it).
    var isAtWordStart: Bool {
        mirror.isEmpty || mirror.last?.isWhitespace == true
    }

    /// The bar is offering alternatives to a correction just made. Nothing else
    /// (a paste button, say) should take its place until the next key.
    var isOfferingCorrectionChoices: Bool {
        guard let correction = validLastCorrection() else { return false }
        return correction.boundary != "\n"
    }

    /// The suggestion bar's three slots (left, middle, right).
    /// - capitalise: Shift is on, so predictions start with a capital.
    /// - predictNext: the letters keys are showing, so next-word predictions make sense.
    /// - emailField: an email box (saved emails come first, without a space after).
    func suggestions(capitalise: Bool, predictNext: Bool, emailField: Bool) -> [Suggestion?] {
        // Just autocorrected: offer what you typed (in the middle) and the other
        // candidates, until the next key. Picking one keeps the space or "." after it.
        // Not after Return: it may have sent a message, and swapping would send another.
        if isOfferingCorrectionChoices, let correction = lastCorrection {
            var others = correction.alternatives.makeIterator()
            return [
                others.next().map { Suggestion(text: $0, replacesCorrection: true) },
                Suggestion(text: correction.original, isTypedWord: true,
                           label: "“\(correction.original)”", replacesCorrection: true),
                others.next().map { Suggestion(text: $0, replacesCorrection: true) },
            ]
        }
        var slots: [Suggestion?]
        if let analysis = analysis() {
            slots = analysis.suggestions
        } else if currentWord().isEmpty, fieldAllowsCorrection, settings.nextWord, predictNext, isAtWordStart {
            // Before a word is started: predict the next word, like Gboard.
            slots = autocorrector.predictions(previous: previousWord(), capitalise: capitalise,
                                              showEmoji: settings.emojiSuggestions,
                                              phrases: settings.phrasePredictions)
        } else {
            slots = [nil, nil, nil]
        }
        while slots.count < 3 { slots.append(nil) }

        // Back at a word that was autocorrected: offer what you typed.
        if let past = correctionAtCursor() {
            slots[0] = Suggestion(text: past.original, label: "“\(past.original)”",
                                  replaceCount: past.corrected.count, restoresOriginal: true)
        }

        // Your saved email / phone / address / shortcuts, in the middle.
        let token = currentToken()
        let personal = ShortcutStore.matches(for: token, emailField: emailField)
        if let first = personal.first {
            slots[1] = Suggestion(text: first, replaceCount: token.count, addsSpace: !emailField)
            if personal.count > 1 {
                slots[2] = Suggestion(text: personal[1], replaceCount: token.count, addsSpace: !emailField)
            }
        }
        return slots
    }

    // MARK: - Implementation: local text mirror
    //
    // The host app's copy of the text (documentContextBeforeInput) updates
    // asynchronously and falls behind when typing fast. Reading it mid-burst made
    // autocorrect delete the wrong number of characters, which looked like missed
    // keys. So the keyboard keeps its own copy of the text before the cursor,
    // updated on every edit it makes, and only re-reads the host's copy after a
    // pause in typing (when it's guaranteed to be up to date).

    private var mirror = ""
    private var lastEditTime: CFTimeInterval = 0
    private let mirrorLimit = 400
    private let idleResyncDelay: CFTimeInterval = 0.6

    private func resyncIfIdle() {
        if now() - lastEditTime > idleResyncDelay { resync() }
    }

    /// Every edit clears the automatic-space state; callers set it again afterwards.
    private func insert(_ text: String) {
        spaceIsAutomatic = false
        field.insertText(text)
        recordInsert(text)
        mirror += text
        if mirror.utf16.count > mirrorLimit * 2 {
            mirror = String(mirror.suffix(mirrorLimit))
        }
        lastEditTime = now()
    }

    private func deleteBackward(_ count: Int = 1) {
        spaceIsAutomatic = false
        if recordingEdits, count > 0 {
            // Remember what's deleted so it can be undone (if we know what it was).
            if mirror.count >= count {
                recordDelete(String(mirror.suffix(count)))
            } else {
                clearEditHistory()
            }
        }
        for _ in 0..<max(count, 0) {
            field.deleteBackward()
            if !mirror.isEmpty { mirror.removeLast() }
        }
        lastEditTime = now()
    }

    /// Moves the cursor by a UTF-16 count worked out from the app's text.
    private func moveCursor(utf16 offset: Int) {
        guard offset != 0 else { return }
        forgetMomentaryState()
        clearEditHistory()
        field.adjustTextPosition(byCharacterOffset: offset)
        lastEditTime = 0
    }

    /// The cursor jumped or the app changed the text: what was true about the last
    /// few keys no longer is.
    private func forgetMomentaryState() {
        spaceIsAutomatic = false
        lastCorrection = nil
        lastKeyWasSpace = false
        wordOffsets.removeAll()
    }

    // MARK: - Implementation: undo / redo
    //
    // Keyboards can't use the app's own undo, so the keyboard remembers what it
    // typed and deleted itself, a word at a time. Moving the cursor (or the app
    // changing the text) clears it, so undo can never edit the wrong place.

    private enum EditOp {
        case insert(String)
        case delete(String)
    }
    private var undoStack: [EditOp] = []
    private var redoStack: [EditOp] = []
    private var recordingEdits = true
    private let maxUndo = 60

    private func clearEditHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
    }

    private func recordInsert(_ text: String) {
        guard recordingEdits, !text.isEmpty else { return }
        redoStack.removeAll()
        // Keep adding to the current word; a new word (after a space) starts a new step.
        if case .insert(let last)? = undoStack.last,
           !(last.last?.isWhitespace == true && text.first?.isWhitespace == false) {
            undoStack[undoStack.count - 1] = .insert(last + text)
        } else {
            undoStack.append(.insert(text))
        }
        if undoStack.count > maxUndo { undoStack.removeFirst() }
    }

    private func recordDelete(_ text: String) {
        guard recordingEdits, !text.isEmpty else { return }
        redoStack.removeAll()
        if case .delete(let previous)? = undoStack.last,
           !(previous.first?.isWhitespace == false && text.last?.isWhitespace == true) {
            undoStack[undoStack.count - 1] = .delete(text + previous)
        } else {
            undoStack.append(.delete(text))
        }
        if undoStack.count > maxUndo { undoStack.removeFirst() }
    }

    // MARK: - Implementation: autocorrection

    private struct Correction {
        let original: String
        let corrected: String
        let boundary: String
        /// Other words that were in the running, offered in the bar afterwards.
        let alternatives: [String]
        /// Its capital letter may only be there because it starts a sentence.
        let startsSentence: Bool
    }
    private var lastCorrection: Correction?
    /// Recent autocorrections, newest last, so going back to one can offer what was typed.
    private var pastCorrections: [Correction] = []
    /// The last thing you did was delete or move the cursor, not type.
    private var wentBack = false
    /// The space before the cursor was added by the keyboard (after a picked
    /// suggestion), so punctuation typed next replaces it: "word " + "." → "word.".
    private var spaceIsAutomatic = false
    private var lastKeyWasSpace = false
    /// Words removed by the current delete slide, newest last, so they can be put back.
    private var swipeDeleted: [String] = []
    /// Where each letter of the current word was touched, relative to the key's centre.
    /// Lets autocorrect tell "edge of e, probably meant w" from "dead centre of e".
    private var wordOffsets: [CGPoint] = []
    private var cachedAnalysis: (key: String, result: Autocorrector.Analysis)?

    /// Punctuation that sits right after a word.
    private static let attachingPunctuation: Set<String> = [".", ",", "!", "?", ":", ";"]

    /// Whether words typed here should be corrected automatically.
    private var autoApplyCorrections: Bool {
        settings.autocorrect && fieldAllowsCorrection
    }

    /// Whether this field gets suggestions at all (not for web addresses, emails, numbers…).
    private var fieldAllowsCorrection: Bool {
        if field.autocorrectionType == .no { return false }
        switch field.keyboardType ?? .default {
        case .URL, .emailAddress, .webSearch, .twitter, .numberPad, .decimalPad,
             .phonePad, .asciiCapableNumberPad, .numbersAndPunctuation:
            return false
        default:
            return true
        }
    }

    /// Replaces the word before the cursor if autocorrect has a better word.
    private func applyAutocorrect(boundary: String) {
        let word = currentWord()
        guard !word.isEmpty, fieldAllowsCorrection else { return }
        let startsSentence = previousWord() == Predictor.sentenceStart
        guard let result = analysis(), let fixed = result.correction, fixed != word else {
            if !wordIsInsideToken(), !cursorIsInsideWord() {
                autocorrector.noteCommitted(learnableForm(word, startsSentence: startsSentence))
            }
            return
        }
        let alternatives = result.suggestions.compactMap { $0 }
            .filter { !$0.isEmoji && !$0.isTypedWord && $0.text != fixed && $0.text != word }
            .map(\.text)
        deleteBackward(word.count)
        insert(fixed)
        let correction = Correction(original: word, corrected: fixed, boundary: boundary,
                                    alternatives: alternatives, startsSentence: startsSentence)
        lastCorrection = correction
        pastCorrections.append(correction)
        if pastCorrections.count > 30 { pastCorrections.removeFirst() }
    }

    /// Autocorrect's verdict on the current word (cached until the word changes).
    private func analysis() -> Autocorrector.Analysis? {
        let word = currentWord()
        guard !word.isEmpty, fieldAllowsCorrection else { return nil }
        let autoApply = autoApplyCorrections && !wordIsInsideToken() && !cursorIsInsideWord()
        let previous = previousWord()
        let showEmoji = settings.emojiSuggestions
        let key = "\(word)|\(wordOffsets.count)|\(autoApply)|\(previous)|\(showEmoji)"
        if let cached = cachedAnalysis, cached.key == key {
            return cached.result
        }
        let result = autocorrector.analyze(word: word, offsets: wordOffsets, previous: previous,
                                           autoApply: autoApply, showEmoji: showEmoji)
        cachedAnalysis = (key, result)
        return result
    }

    /// The last autocorrection, if the text still ends with it (nothing typed since).
    private func validLastCorrection() -> Correction? {
        guard let correction = lastCorrection,
              mirror.hasSuffix(correction.corrected + correction.boundary) else { return nil }
        return correction
    }

    /// An earlier autocorrection the cursor is now at the end of, after going back to it.
    private func correctionAtCursor() -> Correction? {
        guard wentBack else { return nil }
        return pastCorrections.last { past in
            guard mirror.hasSuffix(past.corrected) else { return false }
            return !(mirror.dropLast(past.corrected.count).last?.isLetter ?? false)
        }
    }

    /// You chose what you typed over the correction: learn it and leave it alone from now on.
    private func keepOriginal(_ correction: Correction) {
        cachedAnalysis = nil
        autocorrector.learn(learnableForm(correction.original, startsSentence: correction.startsSentence))
        autocorrector.rejectCorrection(of: correction.original)
        pastCorrections.removeAll { $0.original.lowercased() == correction.original.lowercased() }
    }

    /// "Doomscroll" at the start of a sentence is learned as "doomscroll".
    private func learnableForm(_ word: String, startsSentence: Bool) -> String {
        startsSentence && word.dropFirst().allSatisfy({ !$0.isUppercase }) ? word.lowercased() : word
    }

    /// Typing in the middle of a word: what's before the cursor isn't a whole word, so
    /// it mustn't be corrected or learned.
    private func cursorIsInsideWord() -> Bool {
        field.textAfterCursor?.first?.isLetter ?? false
    }

    /// The word is the end of something that isn't a plain word: an email
    /// ("me@gmail"), a web address or path ("bbc.co", "a/b"), a hashtag, "e.g", "x2b"…
    /// Those are never corrected or learned. Hyphenated words, and words after a
    /// missed space ("hi,teh") or an ellipsis ("well...teh"), still are.
    private func wordIsInsideToken() -> Bool {
        let token = currentToken()
        let word = currentWord()
        guard token.count > word.count else { return false }
        let before = Array(token.dropLast(word.count))
        return before.indices.contains { i in
            let ch = before[i]
            if ch.isNumber || "@#/\\_".contains(ch) { return true }
            // A single dot straight after a letter: "bbc." but not "well...".
            return ch == "." && i > 0 && before[i - 1].isLetter
                && !(i + 1 < before.count && before[i + 1] == ".")
        }
    }

    // MARK: - Implementation: reading the text

    /// Letters (and apostrophes) directly before the cursor.
    private func currentWord() -> String {
        var chars: [Character] = []
        for ch in mirror.reversed() {
            guard ch.isLetter || ch == "'" || ch == "\u{2019}" else { break }
            chars.append(ch)
        }
        var word = String(chars.reversed())
        while let first = word.first, first == "'" || first == "\u{2019}" {
            word.removeFirst()
        }
        return word
    }

    /// The word before the current one, or "<s>" at the start of a sentence.
    private func previousWord() -> String {
        var text = Substring(mirror)
        // Skip the word being typed.
        while let last = text.last, last.isLetter || last == "'" || last == "\u{2019}" {
            text = text.dropLast()
        }
        // Skip spaces and commas between words.
        while let last = text.last, last == " " || last == "," || last == "\u{00A0}" {
            text = text.dropLast()
        }
        guard let last = text.last, last.isLetter || last == "'" || last == "\u{2019}" else {
            return Predictor.sentenceStart
        }
        var word: [Character] = []
        for ch in text.reversed() {
            if ch.isLetter || ch == "'" || ch == "\u{2019}" { word.append(ch) } else { break }
        }
        return String(word.reversed())
    }

    /// Everything typed since the last space (for emails, shortcuts…).
    private func currentToken() -> String {
        var chars: [Character] = []
        for ch in mirror.reversed() {
            if ch.isWhitespace { break }
            chars.append(ch)
            if chars.count > 80 { return "" }
        }
        return String(chars.reversed())
    }

    /// Characters to delete to remove the last word (plus any spaces or punctuation after it).
    private func lastWordLength() -> Int {
        var count = 0
        var sawWordChar = false
        for ch in mirror.reversed() {
            if ch.isWhitespace || ch.isPunctuation {
                if sawWordChar { break }
            } else {
                sawWordChar = true
            }
            count += 1
        }
        return max(count, 1)
    }

    private static func isSentenceStart(_ before: String) -> Bool {
        guard let last = before.last else { return true }
        if last.isNewline { return true }
        guard last == " " else { return false }
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        guard let end = trimmed.last else { return true }
        return end == "." || end == "!" || end == "?" || end.isNewline
    }

    /// UTF-16 length of the spaces and then the word next to the cursor, going outwards.
    private static func wordSpan<S: Sequence>(_ characters: S) -> Int where S.Element == Character {
        var length = 0
        var sawWord = false
        for ch in characters {
            let isWordChar = ch.isLetter || ch.isNumber || ch == "'" || ch == "\u{2019}"
            if isWordChar {
                sawWord = true
            } else if sawWord {
                break
            }
            length += ch.utf16.count
        }
        return length
    }
}
