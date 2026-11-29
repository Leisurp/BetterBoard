import UIKit

/// Gboard-style autocorrect: decides what (if anything) to replace the current word
/// with, and what to show in the suggestion bar.
///
/// - `WordModel` ranks words by touch position + word frequency (the Gboard part).
/// - Apple's spell checker (`UITextChecker`, Australian English) decides which words
///   are valid and fixes spelling to the Australian form ("color" → "colour").
/// - Your contacts / text replacements and words you've taught it are never corrected.
final class Autocorrector {
    struct Analysis {
        let word: String
        /// What to replace the word with when space/punctuation is typed (nil = leave it).
        let correction: String?
        /// Suggestion bar: [left, middle, right].
        let suggestions: [Suggestion?]
    }

    /// How the evidence is weighed. Set with scripts/autocorrect-bench.
    enum Tuning {
        /// Weight of "this word often follows the last one".
        static var context: Float = 0.8
        /// Bonus for Apple's top guess (halved for the second, and so on).
        static var guess: Float = 1.2
        static var guessEdit: Float = 3.5
        /// How far a listed word that isn't in the dictionary is trusted, 0...1.
        static var unlistedTrust: Float = 0.4
        static var name: Float = 3
        /// How well known a name must be to be capitalised for you.
        static var capitalFreq: Float = 7.3
        static var junk: Float = 1.5
        /// How much better than what was typed a correction must be.
        static var unknownMargin: Float = 1
        static var knownMargin: Float = 6
        static var nameMargin: Float = 3
        static var knownMaxCost: Float = 2.5
        /// Cost of a missed space, and of hitting a letter instead of it.
        static var missedSpace: Float = 3
        static var split: Float = 3
        static var spaceSlip: Float = 3
        static var costScale: Float = 1
    }

    /// The furthest a correction may be from what was typed. Short words have so many
    /// neighbours that only a small slip is believable ("btw" is not "the").
    private static func maxCost(length n: Int) -> Float {
        let table: [Float] = [0, 0, 1.8, 2.6, 4.2, 5.2]
        return Tuning.costScale * (n < table.count ? table[n] : min(3 + 0.5 * Float(n), 8.5))
    }

    let model = WordModel()
    let predictor = Predictor()
    private let checker = UITextChecker()
    let language: String

    /// Lowercased word → how you typed it.
    private var learned: [String: String]
    private var lexiconWords: [String: String] = [:]
    /// Text replacements from iOS Settings (e.g. "omw" → "On my way!").
    private var replacements: [String: String] = [:]
    private var pendingWords: [String: Int] = [:]
    private var checkerCache: [String: Bool] = [:]
    private var guessCache: [String: [String]] = [:]
    /// Words whose autocorrection you undid. They're never auto-corrected again
    /// (even with "Learn new words" off), only suggested.
    private var rejected: Set<String>
    private let rejectedKey = "rejectedCorrections"
    private let maxRejected = 500

    private let learnedKey = "learnedWords"
    private var blockOffensive: Bool { KeyboardSettings.shared.blockOffensive }
    private var learningOn: Bool { KeyboardSettings.shared.learnWords }

    private func isBlocked(_ lower: String) -> Bool {
        blockOffensive && Lexicon.blocked.contains(lower)
    }
    /// Words (and emoji) you've told the keyboard to stop suggesting, lowercased.
    private var removed: Set<String>
    private let removedKey = "removedWords"
    private let learnedLogFreq: Float = 10
    private let lexiconLogFreq: Float = 9

    init() {
        let available = UITextChecker.availableLanguages
        language = ["en_AU", "en_GB", "en"].first(where: { available.contains($0) })
            ?? available.first(where: { $0.hasPrefix("en") })
            ?? "en_GB"
        let stored = UserDefaults.standard.stringArray(forKey: learnedKey) ?? []
        learned = Dictionary(stored.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        removed = Set(UserDefaults.standard.stringArray(forKey: removedKey) ?? [])
        rejected = Set(UserDefaults.standard.stringArray(forKey: rejectedKey) ?? [])
        model.load { [weak self] in self?.addUserWordsToModel() }
        predictor.load()
    }

    // MARK: Next-word predictions

    /// Suggestions before a word is started: likely next words (best in the middle,
    /// like Gboard) and an emoji for the previous word on the right.
    func predictions(previous: String?, capitalise: Bool, showEmoji: Bool, phrases: Bool) -> [Suggestion?] {
        func capitalised(_ text: String) -> String {
            capitalise ? text.prefix(1).uppercased() + text.dropFirst() : text
        }
        let words = predictor.predictions(after: previous, limit: 6)
            .filter { !isBlocked($0.lowercased()) && !removed.contains($0.lowercased()) }
            .map(capitalised)
        var slots: [Suggestion?] = [nil, nil, nil]
        let order = [1, 0, 2] // best word in the middle
        for (rank, word) in words.prefix(3).enumerated() {
            slots[order[rank]] = Suggestion(text: word, isPrediction: true)
        }
        // Several words at once when the next ones are very likely (Smart Compose-ish).
        if phrases {
            let phrase = predictor.phrase(after: previous)
            if phrase.count >= 2, !phrase.contains(where: { isBlocked($0.lowercased()) || removed.contains($0.lowercased()) }) {
                slots[0] = Suggestion(text: capitalised(phrase.joined(separator: " ")), isPrediction: true)
            }
        }
        if showEmoji, let previous, previous != Predictor.sentenceStart,
           let emoji = predictor.emoji(for: previous).first(where: { !removed.contains($0) }) {
            slots[2] = Suggestion(text: emoji, isEmoji: true)
        }
        return slots
    }

    /// Bonus for words that often follow the previous word ("I'm" → "from" over "form").
    /// Not at the start of a sentence: the data only lists six words there ("I", "the",
    /// "he"…), and boosting just those turned "Hwo" into "He" instead of "How".
    private func contextBonus(previous: String?, word: String, logFreq: Float) -> Float {
        guard let previous else { return 0 }
        return Tuning.context * predictor.association(previous: previous, next: word,
                                                      logProbability: logFreq - model.logTotal)
    }

    private func addUserWordsToModel() {
        for word in learned.values { model.addUserWord(word, logFreq: learnedLogFreq) }
        for word in lexiconWords.values { model.addUserWord(word, logFreq: lexiconLogFreq) }
    }

    func loadLexicon(from controller: UIInputViewController) {
        controller.requestSupplementaryLexicon { [weak self] lexicon in
            let entries = lexicon.entries.map { ($0.userInput, $0.documentText) }
            DispatchQueue.main.async {
                guard let self else { return }
                for (input, text) in entries {
                    let key = input.lowercased()
                    if key == text.lowercased() {
                        self.lexiconWords[key] = text
                        self.model.addUserWord(text, logFreq: self.lexiconLogFreq)
                    } else {
                        self.replacements[key] = text
                    }
                }
            }
        }
    }

    // MARK: Analysis

    /// - Parameters:
    ///   - offsets: where each letter of the word was touched, relative to the centre
    ///     of the key that was hit, in key-pitch units (zeros if unknown).
    ///   - previous: the word before this one ("<s>" at the start of a sentence).
    ///   - autoApply: whether the "Auto-correction" setting is on.
    ///   - showEmoji: whether to offer an emoji for the word.
    func analyze(word: String, offsets: [CGPoint], previous: String?,
                 autoApply: Bool, showEmoji: Bool) -> Analysis {
        let typed = Suggestion(text: word, isTypedWord: true)
        // Quotes mean "keep exactly what I typed" (Apple).
        let quoted = Suggestion(text: word, isTypedWord: true, label: "“\(word)”")
        let lower = word.lowercased()

        if let replacement = replacements[lower] {
            return Analysis(word: word,
                            correction: autoApply ? replacement : nil,
                            suggestions: [autoApply ? quoted : typed, Suggestion(text: replacement, isAutocorrect: autoApply), nil])
        }

        guard model.isReady, let letters = Self.encode(word), !letters.isEmpty,
              letters.count <= WordModel.maxLength else {
            return Analysis(word: word, correction: nil, suggestions: [nil, typed, nil])
        }

        let input = makeInput(letters: letters, offsets: offsets)
        let n = letters.count
        let isAllCaps = word.count > 1 && word == word.uppercased()
        let hasInnerCaps = word.dropFirst().contains { $0.isUppercase } && !isAllCaps
        let leaveAlone = isAllCaps || hasInnerCaps || rejected.contains(lower)
        // A capital in the middle of a sentence was typed on purpose: probably a
        // name, so only correct it when the evidence is strong.
        let looksLikeName = word.first?.isUppercase == true && !isAllCaps
            && previous != nil && previous != Predictor.sentenceStart

        // What did they type?
        let exact = model.exactMatches(input)
        let listed = exact.first { !$0.display.contains("'") }
        let yours = learned[lower] != nil || lexiconWords[lower] != nil
        let typedContraction = lower.contains("'") || lower.contains("\u{2019}")
            ? exact.first { $0.display.contains("'") } : nil
        let inDictionary = checkerKnows(word) || checkerKnows(lower)
        let knownLocally = yours || inDictionary || typedContraction != nil || Lexicon.informal.contains(lower)
        // The word list includes common misspellings ("seperate"), so a listed word that
        // isn't in the dictionary only counts for something.
        let typedFreq: Float = knownLocally ? max(listed?.logFreq ?? 0, 4)
            : (listed?.logFreq ?? 0) * Tuning.unlistedTrust
        let typedScore = touchCost(offsets: offsets, count: n) - WordModel.frequencyWeight * typedFreq
            - contextBonus(previous: previous, word: lower, logFreq: max(typedFreq, 4))

        // Spellings that are always fixed: "i" → "I", "dont" → "don't", "color" → "colour",
        // "monday" → "Monday".
        var forced: String?
        if lower == "i" {
            forced = "I"
        } else if let typedContraction {
            forced = typedContraction.display.hasPrefix("I") ? typedContraction.display : nil
        } else if let contraction = exact.first(where: { $0.display.contains("'") && !$0.suggestOnly }) {
            forced = contraction.display
        } else if !yours, let fixed = Lexicon.misspellings[lower] ?? Lexicon.casing[lower] {
            forced = fixed
        } else if !knownLocally, word == lower, n >= 3, let listed, listed.logFreq > Tuning.capitalFreq,
                  checkerKnows(lower.prefix(1).uppercased() + lower.dropFirst()) {
            // Only well-known names: "herat" is more likely "heart" than the city.
            forced = lower.prefix(1).uppercased() + lower.dropFirst()
        } else if !knownLocally, listed != nil, let local = localSpelling(of: lower) {
            forced = local
        }

        // Ranked alternatives (touch + frequency), in Australian spelling.
        struct Alternative {
            let text: String
            let score: Float
            let cost: Float
            /// Only offered in the bar, never applied automatically.
            let barOnly: Bool
        }
        var alternatives: [Alternative] = []
        var seen: Set<String> = [lower]
        // Apple's own guesses for a misspelling, best first. They reach spellings the
        // touch model can't ("tounge" → "tongue").
        let guesses = !knownLocally && forced == nil && n >= 4 ? appleGuesses(for: lower) : []
        let singleGuesses = guesses.filter { !$0.contains(" ") && !$0.contains("-") }
        func guessBonus(_ key: String) -> Float {
            guard let rank = singleGuesses.firstIndex(where: { $0.lowercased() == key }) else { return 0 }
            return Tuning.guess / Float(rank + 1)
        }
        func consider(_ c: WordModel.Candidate, penalty: Float, barOnly: Bool) {
            guard !(c.blocked && blockOffensive), let text = localForm(c) else { return }
            let key = text.lowercased()
            guard !seen.contains(key), !removed.contains(key) else { return }
            seen.insert(key)
            var score = c.score + penalty - contextBonus(previous: previous, word: key, logFreq: c.logFreq)
                - guessBonus(key)
            // Names only when nothing else fits ("liason" is not "Jason").
            if text.first?.isUppercase == true, word.first?.isUppercase == false,
               !text.hasPrefix("I'"), text != "I", !c.isUserWord { score += Tuning.name }
            // Words Apple's dictionary doesn't have are often junk in the list.
            if !c.isUserWord, !text.contains("'"), !checkerKnows(text) { score += Tuning.junk }
            alternatives.append(Alternative(text: matchCase(text, to: word), score: score, cost: c.cost,
                                            barOnly: barOnly || c.suggestOnly))
        }
        // Same letters, different word ("its" → "it's") comes first.
        for c in exact where c.display.lowercased() != lower { consider(c, penalty: -100, barOnly: true) }
        for c in model.decode(input, limit: 6) { consider(c, penalty: 0, barOnly: false) }
        for guess in singleGuesses.prefix(3) {
            let key = guess.lowercased()
            guard !seen.contains(key), !removed.contains(key), !isBlocked(key),
                  let guessLetters = Self.encode(guess), let first = guessLetters.first, first == letters[0] else { continue }
            seen.insert(key)
            let logFreq = model.word(spelled: guessLetters[...])?.logFreq ?? 5
            let cost = Tuning.guessEdit * Float(Self.editDistance(letters, guessLetters))
            let score = cost - WordModel.frequencyWeight * logFreq - guessBonus(key)
                - contextBonus(previous: previous, word: key, logFreq: logFreq)
            alternatives.append(Alternative(text: matchCase(guess, to: word), score: score, cost: cost, barOnly: false))
        }
        // Two words run together ("thankyou"), or the key under the space bar hit instead of it.
        if !knownLocally, let split = splitWords(letters: letters, offsets: offsets, previous: previous) {
            // Apple suggests the same split: that settles it.
            let agreed = guesses.contains { $0.replacingOccurrences(of: "-", with: " ").lowercased() == split.text.lowercased() }
            alternatives.append(Alternative(text: matchCase(split.text, to: word), score: split.score - (agreed ? Tuning.split : 0),
                                            cost: split.cost, barOnly: false))
        }
        // Completions that commonly follow the previous word ("how m" → "many").
        let typedLetters = Predictor.lettersOnly(word)
        for (rank, p) in predictor.predictions(after: previous, startingWith: typedLetters).prefix(3).enumerated() {
            let key = p.word.lowercased()
            guard !seen.contains(key), !isBlocked(key), !removed.contains(key) else { continue }
            seen.insert(key)
            alternatives.append(Alternative(text: matchCase(p.word, to: word),
                                            score: -30 + Float(rank), cost: 0, barOnly: true))
        }
        // Other completions rank below similar-scoring corrections and are never auto-applied.
        for c in model.completions(input, limit: 4) { consider(c, penalty: 2.5, barOnly: true) }
        alternatives.sort { $0.score < $1.score }

        // Decide whether to autocorrect.
        var correction: String?
        if autoApply && !leaveAlone {
            if let forced, !removed.contains(forced.lowercased()) {
                correction = matchCase(forced, to: word)
            } else if n >= 2, !yours, typedContraction == nil {
                // Single letters ("a", "e.g.", initials) are only ever fixed by the rules above,
                // and your own words never are.
                var margin = knownLocally ? Tuning.knownMargin : Tuning.unknownMargin
                if looksLikeName { margin += Tuning.nameMargin }
                let maxCost = knownLocally ? Tuning.knownMaxCost : Self.maxCost(length: n)
                if let best = alternatives.first(where: { !$0.barOnly && $0.cost <= maxCost }),
                   best.score < typedScore - margin {
                    correction = best.text
                }
            }
        }

        // Suggestion bar, Gboard style.
        var others = alternatives.map { $0.text }.filter { $0 != correction }
        func next() -> Suggestion? {
            others.isEmpty ? nil : Suggestion(text: others.removeFirst())
        }
        var suggestions: [Suggestion?]
        if let correction {
            suggestions = [quoted, Suggestion(text: correction, isAutocorrect: true), next()]
        } else if knownLocally || listed != nil {
            suggestions = [next(), typed, next()]
        } else {
            suggestions = [typed, next(), next()]
        }
        // Emoji for the word (or what it'll be corrected to) on the right, like Gboard.
        if showEmoji, let emoji = predictor.emoji(for: correction ?? lower).first(where: { !removed.contains($0) }) {
            suggestions[2] = Suggestion(text: emoji, isEmoji: true)
        }
        return Analysis(word: word, correction: correction, suggestions: suggestions)
    }

    // MARK: Learning

    /// Called when a word is finished without being corrected. Words you type twice
    /// that the dictionary doesn't know get learned (Gboard does the same).
    func noteCommitted(_ word: String) {
        let lower = word.lowercased()
        guard learningOn, word.count >= 2, Self.encode(word) != nil, learned[lower] == nil,
              !removed.contains(lower) else { return }
        if checkerKnows(word) || checkerKnows(lower) { return }
        if model.isReady, let letters = Self.encode(word),
           model.exactMatches(makeInput(letters: letters, offsets: [])).contains(where: { !$0.display.contains("'") }) {
            return
        }
        pendingWords[lower, default: 0] += 1
        if pendingWords[lower, default: 0] >= 2 {
            learn(word)
        }
    }

    func learn(_ word: String) {
        let lower = word.lowercased()
        guard learningOn, !lower.isEmpty, Self.encode(word) != nil else { return }
        // Choosing a word yourself brings it back if it was removed.
        if removed.remove(lower) != nil {
            UserDefaults.standard.set(Array(removed), forKey: removedKey)
        }
        pendingWords[lower] = nil
        // Ordinary words don't need learning (and would clutter the learned list).
        if checkerKnows(word) || checkerKnows(lower) || lower.contains("'") { return }
        learned[lower] = word
        model.addUserWord(word, logFreq: learnedLogFreq)
        save()
    }

    /// You undid an autocorrection of this word: never auto-correct it again.
    func rejectCorrection(of word: String) {
        let lower = word.lowercased()
        guard !lower.isEmpty, rejected.insert(lower).inserted else { return }
        if rejected.count > maxRejected, let any = rejected.first(where: { $0 != lower }) {
            rejected.remove(any)
        }
        UserDefaults.standard.set(Array(rejected), forKey: rejectedKey)
    }

    private func allowCorrection(of lower: String) {
        guard rejected.remove(lower) != nil else { return }
        UserDefaults.standard.set(Array(rejected), forKey: rejectedKey)
    }

    /// Stop suggesting this word or emoji (hold it in the suggestion bar). If the
    /// keyboard learned it, it's forgotten too.
    func remove(_ text: String) {
        let lower = text.lowercased()
        removed.insert(lower)
        allowCorrection(of: lower)
        pendingWords[lower] = nil
        if learned.removeValue(forKey: lower) != nil {
            model.removeAllUserWords()
            addUserWordsToModel()
            save()
        }
        UserDefaults.standard.set(Array(removed), forKey: removedKey)
    }

    /// Words the keyboard has learned, A–Z.
    var learnedWords: [String] {
        learned.values.sorted { $0.lowercased() < $1.lowercased() }
    }

    /// Words and emoji you've told it to stop suggesting, A–Z.
    var removedWords: [String] {
        removed.sorted()
    }

    /// Forget one learned word (and let it be auto-corrected again).
    func forget(_ word: String) {
        let lower = word.lowercased()
        allowCorrection(of: lower)
        guard learned.removeValue(forKey: lower) != nil else { return }
        pendingWords[lower] = nil
        model.removeAllUserWords()
        addUserWordsToModel()
        save()
    }

    /// Suggest a removed word again.
    func restore(_ word: String) {
        guard removed.remove(word.lowercased()) != nil else { return }
        UserDefaults.standard.set(Array(removed), forKey: removedKey)
    }

    /// Forgets learned words and brings back removed suggestions.
    func resetLearned() {
        removed.removeAll()
        UserDefaults.standard.set([String](), forKey: removedKey)
        rejected.removeAll()
        UserDefaults.standard.set([String](), forKey: rejectedKey)
        learned.removeAll()
        pendingWords.removeAll()
        model.removeAllUserWords()
        for word in lexiconWords.values { model.addUserWord(word, logFreq: lexiconLogFreq) }
        save()
    }

    private func save() {
        UserDefaults.standard.set(Array(learned.values), forKey: learnedKey)
    }

    // MARK: Helpers

    /// Letter indices (a = 0 … z = 25), skipping apostrophes. Nil for anything else
    /// (accents, digits), which the model doesn't handle.
    static func encode(_ word: String) -> [UInt8]? {
        var result: [UInt8] = []
        for scalar in word.lowercased().unicodeScalars {
            let v = scalar.value
            if v >= 97 && v <= 122 {
                result.append(UInt8(v - 97))
            } else if scalar == "'" || scalar == "\u{2019}" {
                continue
            } else {
                return nil
            }
        }
        return result
    }

    private func makeInput(letters: [UInt8], offsets: [CGPoint]) -> WordModel.Input {
        let n = letters.count
        var x = [Float](repeating: 0, count: n)
        var y = [Float](repeating: 0, count: n)
        let usable = offsets.suffix(n)
        let pad = n - usable.count
        for (i, letter) in letters.enumerated() {
            x[i] = WordModel.keyX[Int(letter)]
            y[i] = WordModel.keyY[Int(letter)]
            if i >= pad {
                let offset = usable[usable.startIndex + (i - pad)]
                x[i] += Float(offset.x)
                y[i] += Float(offset.y)
            }
        }
        return WordModel.Input(letters: letters, x: x, y: y)
    }

    /// How far the touches were from the centres of the keys that were hit.
    private func touchCost(offsets: [CGPoint], count: Int) -> Float {
        offsets.suffix(count).reduce(0) { total, o in
            total + min(2 * Float(o.x * o.x + o.y * o.y), 7)
        }
    }

    /// Apple's guesses for a misspelled word, best first (may include splits: "thank you").
    private func appleGuesses(for word: String) -> [String] {
        if let cached = guessCache[word] { return cached }
        let range = NSRange(location: 0, length: (word as NSString).length)
        let found = (checker.guesses(forWordRange: range, in: word, language: language) ?? [])
        if guessCache.count > 1000 { guessCache.removeAll() }
        guessCache[word] = found
        return found
    }

    /// Edits between two spellings (a swap of neighbouring letters counts as one).
    private static func editDistance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var rows = [Array(0...b.count)]
        for i in 1...max(a.count, 1) where i <= a.count {
            var row = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...max(b.count, 1) where j <= b.count {
                row[j] = min(rows[i - 1][j] + 1, row[j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    row[j] = min(row[j], rows[i - 2][j - 2] + 1)
                }
            }
            rows.append(row)
        }
        return rows[a.count][b.count]
    }

    /// Keys along the top edge of the space bar (c, v, b, n, m).
    private static let aboveSpace: Set<UInt8> = [2, 21, 1, 13, 12]

    /// Best way to read the letters as two common words, if there is one.
    private func splitWords(letters: [UInt8], offsets: [CGPoint], previous: String?)
        -> (text: String, score: Float, cost: Float)? {
        let n = letters.count
        guard n >= 3 else { return nil }
        var best: (text: String, score: Float, cost: Float)?
        func part(_ slice: ArraySlice<UInt8>) -> WordModel.Candidate? {
            guard let c = model.word(spelled: slice), !c.blocked, !c.display.contains("'") else { return nil }
            switch slice.count {
            case 1: return c.display == "I" || c.display == "a" ? c : nil
            case 2: return c.logFreq > 12.2 && checkerKnows(c.display) ? c : nil
            default: return c.logFreq > 9 && checkerKnows(c.display) ? c : nil
            }
        }
        func tryPair(_ left: ArraySlice<UInt8>, _ right: ArraySlice<UInt8>, cost: Float) {
            guard let l = part(left), let r = part(right) else { return }
            let pair = predictor.pairCount(previous: l.display, next: r.display)
            // Words not known to go together must both be everyday ones.
            if pair == 0, min(l.logFreq, r.logFreq) < 10.5 || min(left.count, right.count) < 3 { return }
            let link = predictor.association(previous: l.display, next: r.display,
                                             logProbability: r.logFreq - model.logTotal)
            let score = cost - WordModel.frequencyWeight * (l.logFreq + r.logFreq - model.logTotal) - link
                - contextBonus(previous: previous, word: l.display, logFreq: l.logFreq)
            let text = l.display + " " + r.display
            if score < (best?.score ?? .infinity) { best = (text, score, cost) }
        }
        for i in 1..<n { tryPair(letters[..<i], letters[i...], cost: Tuning.missedSpace) }
        if n >= 5 {
            for i in 2..<(n - 1) where Self.aboveSpace.contains(letters[i]) {
                // Touched low on the key: likelier to have been meant for the space bar.
                let low = offsets.count == n ? max(-0.5, min(0.5, Float(offsets[i].y))) : 0
                tryPair(letters[..<i], letters[(i + 1)...], cost: Tuning.spaceSlip - 2 * low)
            }
        }
        return best
    }

    /// Loads Apple's dictionary ahead of the first key press (the first lookup is slow).
    func warmUp() {
        _ = checkerKnows("hello")
        _ = appleGuesses(for: "helo")
    }

    private func checkerKnows(_ word: String) -> Bool {
        if let cached = checkerCache[word] { return cached }
        let range = NSRange(location: 0, length: (word as NSString).length)
        let miss = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language)
        let known = miss.location == NSNotFound
        if checkerCache.count > 4000 { checkerCache.removeAll() }
        checkerCache[word] = known
        return known
    }

    /// A dictionary word in its correct Australian form and capitalisation.
    private func localForm(_ c: WordModel.Candidate) -> String? {
        let word = c.display
        if c.isUserWord || word.contains("'") || word == "I" { return word }
        if checkerKnows(word) { return word }
        let capitalised = word.prefix(1).uppercased() + word.dropFirst()
        if checkerKnows(capitalised) { return capitalised }
        if let local = localSpelling(of: word) { return local }
        // Slang and informal words ("gonna", "lol") that Apple's dictionary lacks.
        return word
    }

    /// US → Australian spelling ("color" → "colour", "organize" → "organise").
    private func localSpelling(of word: String) -> String? {
        guard !checkerKnows(word) else { return nil }
        for variant in Self.spellingVariants(of: word) where checkerKnows(variant) {
            return variant
        }
        return nil
    }

    private static let suffixRules: [(String, String)] = [
        ("ization", "isation"), ("izations", "isations"), ("ize", "ise"), ("izes", "ises"),
        ("ized", "ised"), ("izing", "ising"), ("izer", "iser"), ("yze", "yse"), ("yzed", "ysed"),
        ("yzing", "ysing"), ("eled", "elled"), ("eling", "elling"), ("eler", "eller"),
        ("er", "re"), ("ers", "res"), ("og", "ogue"), ("ogs", "ogues"),
        ("ense", "ence"), ("ment", "ement"), ("old", "ould"), ("olt", "oult"), ("uver", "uvre"),
    ]

    static func spellingVariants(of word: String) -> [String] {
        var variants: [String] = []
        for (us, uk) in suffixRules where word.hasSuffix(us) {
            variants.append(String(word.dropLast(us.count)) + uk)
        }
        // color → colour, favorite → favourite, behavior → behaviour
        var search = word.startIndex
        while let range = word.range(of: "or", range: search..<word.endIndex) {
            if range.lowerBound > word.startIndex {
                variants.append(word.replacingCharacters(in: range, with: "our"))
            }
            search = range.upperBound
        }
        if word == "gray" { variants.append("grey") }
        if word == "mom" { variants.append("mum") }
        return variants
    }

    private func matchCase(_ text: String, to word: String) -> String {
        if word.count > 1, word == word.uppercased(), word != word.lowercased() {
            return text.uppercased()
        }
        if let first = word.first, first.isUppercase {
            return text.prefix(1).uppercased() + text.dropFirst()
        }
        return text
    }
}
