import UIKit
import UniformTypeIdentifiers

/// iOS entry point for the keyboard: the views, the panels and the Shift key.
/// What happens to the text (autocorrect, undo, the automatic space…) is the
/// Typing session's job; this passes key presses to it and shows the results.
final class KeyboardViewController: UIInputViewController {
    private let settings = KeyboardSettings.shared
    private let autocorrector = Autocorrector()
    private let suggestionBar = SuggestionBar()
    private let keyboardView = KeyboardView()
    private var settingsPanel: SettingsPanel?
    private var editPanel: EditPanel?
    private var emojiPanel: EmojiPanel?
    private var emojiStrip: EmojiResultsStrip?
    /// The search box is searching emoji (not GIFs).
    private var searchIsEmoji = false
    private var barHeightConstraint: NSLayoutConstraint?
    /// Photo behind the keys (custom theme).
    private let backgroundImageView = UIImageView()
    private let feedback = KeyFeedback()
    /// Cached: reading hasFullAccess on every key press isn't free.
    private var fullAccess = false
    /// Something copied in the last little while, offered in the suggestion bar (Gboard).
    /// `text` is nil until it's read: it shows as a Paste button instead of a preview.
    private var recentCopy: (text: String?, date: Date)?
    /// The clipboard change already offered as a Paste button.
    private var offeredChange = -1
    private let recentCopyLifetime: TimeInterval = 120

    // GIFs and clipboard history (need Full Access).
    private let clipboard = ClipboardStore()
    private let giphy = GiphyClient()
    private var gifPanel: GifPanel?
    private var clipboardPanel: ClipboardPanel?
    private var gifSearchField: GifSearchField?
    /// Non-nil while typing a GIF search: keys type into the search box instead.
    private var gifQuery: String?
    private var lastGifQuery: String?
    private var clipboardTimer: Timer?
    private var heightConstraint: NSLayoutConstraint?

    private var shiftState: ShiftState = .off {
        didSet { keyboardView.shiftState = shiftState }
    }
    private var lastShiftTap: Date?
    private var shiftHeldDown = false
    private var typedWhileShiftHeld = false

    /// The text being typed: autocorrect, undo, the automatic space and so on.
    private lazy var session = TypingSession(
        field: ProxyTextField { [unowned self] in self.textDocumentProxy },
        autocorrector: autocorrector, settings: settings)

    private var proxy: UITextDocumentProxy { textDocumentProxy }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        suggestionBar.delegate = self
        suggestionBar.touchForwardTarget = keyboardView
        keyboardView.delegate = self
        keyboardView.onKeyDown = { [weak self] action in
            guard let self else { return }
            self.feedback.keyDown(action, hasFullAccess: self.fullAccess)
        }
        keyboardView.onCursorStep = { [weak self] in
            guard let self else { return }
            self.feedback.tick(hasFullAccess: self.fullAccess)
        }
        fullAccess = hasFullAccess

        backgroundImageView.contentMode = .scaleAspectFill
        backgroundImageView.clipsToBounds = true
        backgroundImageView.isUserInteractionEnabled = false
        backgroundImageView.isHidden = true
        backgroundImageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backgroundImageView)
        NSLayoutConstraint.activate([
            backgroundImageView.topAnchor.constraint(equalTo: view.topAnchor),
            backgroundImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backgroundImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backgroundImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        suggestionBar.translatesAutoresizingMaskIntoConstraints = false
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(suggestionBar)
        // Added after the bar so key popups draw on top of it.
        view.addSubview(keyboardView)

        NSLayoutConstraint.activate([
            suggestionBar.topAnchor.constraint(equalTo: view.topAnchor),
            suggestionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            suggestionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            keyboardView.topAnchor.constraint(equalTo: suggestionBar.bottomAnchor),
            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let barHeight = suggestionBar.heightAnchor.constraint(equalToConstant: Metrics.barHeight)
        barHeight.isActive = true
        barHeightConstraint = barHeight

        let height = view.heightAnchor.constraint(equalToConstant: totalHeight)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        heightConstraint = height

        autocorrector.loadLexicon(from: self)
        // Apple's dictionary is slow the first time, which would delay the first letters.
        DispatchQueue.main.async { [weak self] in self?.autocorrector.warmUp() }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: KeyboardViewController, _: UITraitCollection) in
            controller.updateAppearance()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let field = FieldKind(proxy.keyboardType ?? .default)
        keyboardView.field = field
        if field.usesNumberPad {
            keyboardView.mode = .numberPad
        } else if proxy.keyboardType == .numbersAndPunctuation {
            keyboardView.mode = .numbers
        } else {
            keyboardView.mode = .letters
        }
        session.resync()
        updateForContext()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
    }

    // MARK: System edge gestures
    //
    // iOS holds back touches near the screen edges (left/right swipes, home bar)
    // while it decides whether they're system gestures. That delays or loses fast
    // taps on edge keys and the bottom row, so ask iOS to defer those gestures and
    // stop its recognisers from delaying our touches.

    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        [.left, .right, .bottom]
    }

    private func relaxSystemGestures() {
        var recognizers: [UIGestureRecognizer] = view.window?.gestureRecognizers ?? []
        var ancestor = view.superview
        while let current = ancestor {
            recognizers += current.gestureRecognizers ?? []
            ancestor = current.superview
        }
        for recognizer in recognizers {
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        relaxSystemGestures()
        fullAccess = hasFullAccess
        feedback.prepare(hasFullAccess: fullAccess)
        // Some recognisers are attached after the keyboard appears.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.relaxSystemGestures()
        }
        // The text field's settings are sometimes only available once the keyboard is on screen.
        session.resync()
        updateForContext()
        // Clipboard history: iOS only lets the keyboard look while it's on screen.
        checkClipboard()
        clipboardTimer?.invalidate()
        clipboardTimer = Timer.scheduledTimer(timeInterval: 1.0, target: self,
                                              selector: #selector(checkClipboard),
                                              userInfo: nil, repeats: true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        clipboardTimer?.invalidate()
        clipboardTimer = nil
        giphy.clearImageCache()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        session.textMayHaveChanged()
        updateForContext()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        session.textMayHaveChanged()
        updateAutoShift()
        scheduleSuggestions()
    }

    private var totalHeight: CGFloat {
        (barHeightConstraint?.constant ?? Metrics.barHeight) + keyboardView.preferredHeight
    }

    private func updateHeight() {
        heightConstraint?.constant = totalHeight
    }

    private func updateForContext() {
        if gifQuery == nil {
            keyboardView.returnKeyType = proxy.returnKeyType ?? .default
            // Moved to a different kind of text box (email, web address, phone number…).
            let field = FieldKind(proxy.keyboardType ?? .default)
            if field != keyboardView.field {
                keyboardView.field = field
                if field.usesNumberPad {
                    keyboardView.mode = .numberPad
                } else if keyboardView.mode == .numberPad {
                    keyboardView.mode = .letters
                }
            }
        }
        updateAppearance()
        updateAutoShift()
        scheduleSuggestions()
    }

    private func updateAppearance() {
        let appearance = proxy.keyboardAppearance ?? .default
        let systemDark = appearance == .dark
            || (appearance != .light && traitCollection.userInterfaceStyle == .dark)
        let theme = Theme(style: settings.theme, systemIsDark: systemDark, keyBorders: settings.keyBorders)
        guard !theme.matches(keyboardView.theme) || !theme.matches(suggestionBar.theme) else { return }
        keyboardView.theme = theme
        suggestionBar.theme = theme
        view.backgroundColor = theme.background
        backgroundImageView.image = theme.backgroundImage
        updateBackgroundImageVisibility()
        settingsPanel?.overrideUserInterfaceStyle = theme.isDark ? .dark : .light
    }

    /// The photo shows behind the keys and the edit panel, but not behind panels
    /// full of text (settings, GIFs, clipboard), where it would be hard to read.
    private func updateBackgroundImageVisibility() {
        let busyPanel = settingsPanel != nil || gifPanel != nil || clipboardPanel != nil
        backgroundImageView.isHidden = backgroundImageView.image == nil || busyPanel
    }

    /// After anything is typed: Shift goes back to normal and the bar updates.
    private func afterInsert() {
        // Typing closes the toolbar and brings the suggestions back (Gboard).
        suggestionBar.setExpanded(false)
        if shiftState == .once {
            if shiftHeldDown {
                typedWhileShiftHeld = true
            } else {
                shiftState = .off
            }
        }
        updateAutoShift()
        scheduleSuggestions()
    }

    // MARK: Shift / auto-capitalisation

    private func updateAutoShift() {
        guard shiftState != .locked, !shiftHeldDown, gifQuery == nil else { return }
        guard settings.autocap, keyboardView.mode == .letters else {
            if shiftState == .once { shiftState = .off }
            return
        }

        let shouldCapitalise = session.shouldCapitalise
        shiftState = shouldCapitalise ? .once : .off
    }

    // MARK: Suggestions

    private var suggestionsPending = false

    /// Updates the bar live, like Gboard. Several quick keystrokes queued up
    /// together only cost one update.
    private func scheduleSuggestions() {
        guard !suggestionsPending else { return }
        suggestionsPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.suggestionsPending = false
            self.refreshSuggestions()
        }
    }

    private func refreshSuggestions() {
        guard settings.showSuggestions else {
            suggestionBar.setSuggestions([])
            return
        }
        var slots = session.suggestions(capitalise: shiftState != .off,
                                        predictNext: keyboardView.mode == .letters,
                                        emailField: keyboardView.field == .email)
        // Just-copied text, on the left, until it's used or gets old (Gboard).
        if settings.pasteSuggestion, session.isAtWordStart, !session.isOfferingCorrectionChoices,
           let copy = recentCopy {
            if Date().timeIntervalSince(copy.date) < recentCopyLifetime, !session.text.hasSuffix(copy.text ?? "\u{0}") {
                if let text = copy.text {
                    let preview = text.replacingOccurrences(of: "\n", with: " ")
                    slots[0] = Suggestion(text: text, label: "📋 " + String(preview.prefix(24)),
                                          replaceCount: 0, addsSpace: false, isPaste: true)
                } else {
                    slots[0] = Suggestion(text: "", replaceCount: 0, addsSpace: false, isPaste: true)
                }
            } else {
                recentCopy = nil
            }
        }
        suggestionBar.setSuggestions(slots)
    }

    // MARK: Settings panel

    private func showSettings() {
        guard settingsPanel == nil else { return }
        dismissPanels()
        let panel = SettingsPanel(isDark: keyboardView.theme.isDark, hasFullAccess: hasFullAccess)
        panel.onDone = { [weak self] in self?.hideSettings() }
        panel.onResetLearned = { [weak self] in self?.autocorrector.resetLearned() }
        panel.onOpenThemeEditor = { [weak self] in self?.openApp("betterboard://setup/theme") }
        panel.onOpenShortcuts = { [weak self] in self?.openApp("betterboard://setup/shortcuts") }
        panel.onShowWords = { [weak self] in self?.showWordsPanel() }
        panel.onPreviewFeedback = { [weak self] in
            guard let self else { return }
            self.feedback.preview(hasFullAccess: self.fullAccess)
        }
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: view.topAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        settingsPanel = panel
        keyboardView.isHidden = true
        suggestionBar.isHidden = true
        updateBackgroundImageVisibility()
    }

    /// Learned & removed words, shown on top of the settings.
    private func showWordsPanel() {
        guard let settingsPanel else { return }
        let words = WordsPanel(autocorrector: autocorrector, isDark: keyboardView.theme.isDark)
        words.onBack = { [weak self, weak words] in
            words?.removeFromSuperview()
            self?.session.wordsChanged()
        }
        words.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(words)
        NSLayoutConstraint.activate([
            words.topAnchor.constraint(equalTo: settingsPanel.topAnchor),
            words.leadingAnchor.constraint(equalTo: settingsPanel.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: settingsPanel.trailingAnchor),
            words.bottomAnchor.constraint(equalTo: settingsPanel.bottomAnchor),
        ])
    }

    private func hideSettings() {
        settingsPanel?.removeFromSuperview()
        settingsPanel = nil
        updateBackgroundImageVisibility()
        keyboardView.isHidden = false
        suggestionBar.isHidden = false
        keyboardView.rebuild()
        updateHeight()
        session.resync()
        updateForContext()
    }
}

// MARK: - Key handling

extension KeyboardViewController: KeyboardViewDelegate {
    func keyboardView(_ keyboard: KeyboardView, didType text: String, touchOffset: CGPoint?) {
        if handleGifSearchKey(.text(text)) { return }
        session.type(text, touch: touchOffset, capsLocked: shiftState == .locked)
        afterInsert()
    }

    func keyboardViewDidTapSpace(_ keyboard: KeyboardView) {
        if handleGifSearchKey(.space) { return }
        if session.space(), keyboardView.mode != .letters {
            keyboardView.mode = .letters
        }
        afterInsert()
    }

    func keyboardViewDidTapReturn(_ keyboard: KeyboardView) {
        if handleGifSearchKey(.submit) { return }
        session.newline()
        afterInsert()
    }

    func keyboardView(_ keyboard: KeyboardView, backspaceWholeWord: Bool) {
        if handleGifSearchKey(.backspace) { return }
        suggestionBar.setExpanded(false)
        session.backspace(wholeWord: backspaceWholeWord)
        updateAutoShift()
        scheduleSuggestions()
    }

    // MARK: Slide gestures

    func keyboardView(_ keyboard: KeyboardView, moveCursorBy offset: Int) {
        guard gifQuery == nil else { return }
        session.moveCursor(by: offset)
    }

    func keyboardViewDidEndCursorSlide(_ keyboard: KeyboardView) {
        guard gifQuery == nil else { return }
        session.endCursorSlide()
        updateAutoShift()
        scheduleSuggestions()
    }

    func keyboardView(_ keyboard: KeyboardView, deleteSwipeWords words: Int) {
        guard gifQuery == nil else { return }
        session.deleteWords(words)
        updateAutoShift()
        scheduleSuggestions()
    }

    func keyboardViewDidEndDeleteSwipe(_ keyboard: KeyboardView) {
        session.endDeleteSlide()
    }

    func keyboardViewShiftDown(_ keyboard: KeyboardView) {
        shiftHeldDown = true
        typedWhileShiftHeld = false
        let now = Date()
        if settings.capsLock, let last = lastShiftTap, now.timeIntervalSince(last) < 0.35 {
            shiftState = .locked
            lastShiftTap = nil
            return
        }
        lastShiftTap = now
        shiftState = (shiftState == .off) ? .once : .off
    }

    func keyboardViewShiftUp(_ keyboard: KeyboardView) {
        shiftHeldDown = false
        if typedWhileShiftHeld && shiftState != .locked {
            shiftState = .off
        }
        typedWhileShiftHeld = false
    }

    func keyboardViewDidTapNextKeyboard(_ keyboard: KeyboardView) {
        if settings.emojiPanel {
            showEmojiPanel()
        } else {
            advanceToNextInputMode()
        }
    }

    func keyboardViewDidChangeMode(_ keyboard: KeyboardView) {
        updateHeight()
        updateAutoShift()
    }
}

// MARK: - Suggestion bar

extension KeyboardViewController: SuggestionBarDelegate {
    func suggestionBar(_ bar: SuggestionBar, didPick suggestion: Suggestion) {
        session.pick(suggestion)
        if suggestion.isPaste { recentCopy = nil }
        afterInsert()
    }

    func suggestionBarDidTapSettings(_ bar: SuggestionBar) {
        showSettings()
    }

    func suggestionBarDidTapGif(_ bar: SuggestionBar) {
        showGifPanel(query: nil)
    }

    func suggestionBarDidTapClipboard(_ bar: SuggestionBar) {
        showClipboardPanel()
    }

    func suggestionBarDidTapEdit(_ bar: SuggestionBar) {
        showEditPanel()
    }

    func suggestionBarDidTapEmoji(_ bar: SuggestionBar) {
        showEmojiPanel()
    }

    func suggestionBarDidTapHideKeyboard(_ bar: SuggestionBar) {
        dismissKeyboard()
    }

    func suggestionBar(_ bar: SuggestionBar, didPaste text: String) {
        insertPasted(text)
    }

    /// Text from a Paste button: type it and keep it in the history.
    private func insertPasted(_ text: String) {
        clipboard.accept(text)
        clipboardPanel?.reload()
        recentCopy = nil
        session.insertText(text)
        afterInsert()
    }

    func suggestionBar(_ bar: SuggestionBar, didRemove suggestion: Suggestion) {
        autocorrector.remove(suggestion.text)
        session.wordsChanged()
        refreshSuggestions()
    }
}

// MARK: - GIFs & clipboard

extension KeyboardViewController: GifPanelDelegate, ClipboardPanelDelegate {
    private enum GifSearchKey {
        case text(String), space, backspace, submit
    }

    private var isDark: Bool { keyboardView.theme.isDark }

    /// While searching for GIFs, keys type into the search box instead of the document.
    private func handleGifSearchKey(_ key: GifSearchKey) -> Bool {
        guard var query = gifQuery else { return false }
        switch key {
        case .text(let text):
            query += text
        case .space:
            query += " "
        case .backspace:
            if !query.isEmpty { query.removeLast() }
        case .submit:
            if searchIsEmoji {
                showEmojiPanel()
                return true
            }
            let trimmed = query.trimmingCharacters(in: .whitespaces)
            showGifPanel(query: trimmed.isEmpty ? nil : trimmed)
            return true
        }
        gifQuery = query
        gifSearchField?.setQuery(query)
        if searchIsEmoji { updateEmojiResults(query) }
        if shiftState == .once { shiftState = .off }
        return true
    }

    @objc private func checkClipboard() {
        guard hasFullAccess else { return }
        if settings.clipboardAutoDelete, clipboard.deleteOld(maxAge: 3600) {
            clipboardPanel?.reload()
        }
        // A custom theme sent from the BetterBoard app.
        if CustomThemeStore.receive(from: .general) {
            settings.theme = .custom
            updateAppearance()
        }
        if ShortcutStore.receive(from: .general) {
            scheduleSuggestions()
        }
        if let key = clipboard.takeGiphyKey() {
            settings.giphyKey = key
            if gifPanel != nil { loadGifs(query: lastGifQuery) }
        }
        guard settings.clipboardAutoSave else {
            // Only notice that something was copied (iOS doesn't ask about that) and
            // offer a Paste button; the text is read when you tap it.
            let change = clipboard.currentChangeCount
            if change != offeredChange, clipboard.hasNewCopy() {
                offeredChange = change
                recentCopy = (nil, Date())
                scheduleSuggestions()
                clipboardPanel?.reload()
            }
            return
        }
        let result = clipboard.capture()
        if result.changed, let text = clipboard.items.first?.text {
            recentCopy = (text, Date())
            scheduleSuggestions()
        }
        if let key = result.giphyKey {
            settings.giphyKey = key
            if gifPanel != nil { loadGifs(query: lastGifQuery) }
        }
        if result.changed { clipboardPanel?.reload() }
    }

    private func presentPanel(_ panel: UIView) {
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: view.topAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        keyboardView.isHidden = true
        suggestionBar.isHidden = true
        // Panels are stored after this call, so check on the next turn of the run loop.
        DispatchQueue.main.async { [weak self] in self?.updateBackgroundImageVisibility() }
    }

    /// Back to the normal keyboard.
    private func dismissPanels() {
        editPanel?.removeFromSuperview()
        editPanel = nil
        emojiPanel?.removeFromSuperview()
        emojiPanel = nil
        emojiStrip?.removeFromSuperview()
        emojiStrip = nil
        if searchIsEmoji || barHeightConstraint?.constant != Metrics.barHeight {
            searchIsEmoji = false
            barHeightConstraint?.constant = Metrics.barHeight
            updateHeight()
        }
        gifPanel?.removeFromSuperview()
        gifPanel = nil
        clipboardPanel?.removeFromSuperview()
        clipboardPanel = nil
        gifSearchField?.removeFromSuperview()
        gifSearchField = nil
        gifQuery = nil
        keyboardView.returnKeyType = proxy.returnKeyType ?? .default
        keyboardView.isHidden = false
        suggestionBar.isHidden = false
        updateBackgroundImageVisibility()
        updateAutoShift()
        scheduleSuggestions()
    }

    /// Opens the BetterBoard app. Keyboards have no official way to do this, so find
    /// the app object through the responder chain and call `open(_:options:completionHandler:)`
    /// dynamically (it's hidden from extensions at compile time), as other keyboards do.
    private func openApp(_ link: String) {
        guard let url = URL(string: link) else { return }
        typealias OpenFunction = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current is UIApplication, current.responds(to: selector) {
                let open = unsafeBitCast(current.method(for: selector), to: OpenFunction.self)
                open(current, selector, url as NSURL, NSDictionary(), nil)
                return
            }
            responder = current.next
        }
    }

    // MARK: GIFs

    private func showGifPanel(query: String?) {
        dismissPanels()
        let panel = GifPanel(client: giphy, isDark: isDark, query: query)
        panel.delegate = self
        gifPanel = panel
        lastGifQuery = query
        presentPanel(panel)

        guard hasFullAccess else {
            panel.setState(.needsSetup("""
                GIFs need a quick one-time setup.
                Turn on Full Access so the keyboard can fetch GIFs and copy them for pasting, \
                and add a free Giphy key so it can search them.
                """))
            return
        }
        checkClipboard() // picks up a key the app just sent
        guard let key = settings.giphyKey, !key.isEmpty else {
            panel.setState(.needsSetup("""
                Almost there! GIFs come from Giphy, which needs a free key.
                The app walks you through getting one (about 2 minutes).
                """))
            return
        }
        giphy.apiKey = key
        loadGifs(query: query)
    }

    private func loadGifs(query: String?) {
        guard let panel = gifPanel else { return }
        giphy.apiKey = settings.giphyKey
        panel.setState(.loading)
        let completion: (Result<[GifItem], GiphyClient.Failure>) -> Void = { [weak self, weak panel] result in
            guard let self, let panel, panel === self.gifPanel else { return }
            switch result {
            case .success(let items):
                panel.setState(.items(items))
            case .failure(.badKey):
                panel.setState(.needsSetup("Giphy didn't accept your key. Check it in the BetterBoard app."))
            case .failure(.offline):
                panel.setState(.message("Can't reach Giphy. Check your internet connection."))
            case .failure(.server):
                panel.setState(.message("Giphy isn't responding right now. Try again in a moment."))
            }
        }
        if let query, !query.isEmpty {
            giphy.search(query, completion: completion)
        } else {
            giphy.trending(completion: completion)
        }
    }

    private func startGifSearch() {
        gifPanel?.removeFromSuperview()
        gifPanel = nil
        let field = GifSearchField(isDark: isDark)
        field.onCancel = { [weak self] in
            guard let self else { return }
            self.showGifPanel(query: self.lastGifQuery)
        }
        field.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(field)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: view.topAnchor),
            field.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            field.heightAnchor.constraint(equalToConstant: Metrics.barHeight),
        ])
        gifSearchField = field
        gifQuery = ""
        if keyboardView.mode != .letters { keyboardView.mode = .letters }
        keyboardView.returnKeyType = .search
        keyboardView.isHidden = false
        suggestionBar.isHidden = true
        shiftState = .off
    }

    func gifPanelClose(_ panel: GifPanel) {
        dismissPanels()
    }

    func gifPanelBeginSearch(_ panel: GifPanel) {
        startGifSearch()
    }

    func gifPanelOpenSetup(_ panel: GifPanel) {
        openApp("betterboard://setup/gifs")
    }

    func gifPanel(_ panel: GifPanel, didSelectCategory query: String?) {
        lastGifQuery = query
        loadGifs(query: query)
    }

    func gifPanel(_ panel: GifPanel, didPick item: GifItem) {
        panel.showToast("Copying GIF…")
        giphy.download(item.shareURL) { [weak self, weak panel] data in
            guard let self, let panel else { return }
            guard let data else {
                panel.showToast("Couldn't download that GIF")
                return
            }
            // Keyboards can only type text, so the GIF goes on the clipboard (as Gboard does).
            UIPasteboard.general.setData(data, forPasteboardType: UTType.gif.identifier)
            self.clipboard.ignoreCurrentClipboard()
            panel.showToast("GIF copied! Tap the text box and choose Paste")
        }
    }

    // MARK: Clipboard

    private func showClipboardPanel() {
        if settings.clipboardAutoDelete { clipboard.deleteOld(maxAge: 3600) }
        dismissPanels()
        if hasFullAccess { checkClipboard() }
        let panel = ClipboardPanel(store: clipboard, isDark: isDark, hasFullAccess: hasFullAccess)
        panel.delegate = self
        clipboardPanel = panel
        presentPanel(panel)
    }

    func clipboardPanelClose(_ panel: ClipboardPanel) {
        dismissPanels()
    }

    func clipboardPanelOpenSetup(_ panel: ClipboardPanel) {
        openApp("betterboard://setup/clipboard")
    }

    func clipboardPanel(_ panel: ClipboardPanel, didPaste text: String) {
        insertPasted(text)
        dismissPanels()
    }

    func clipboardPanel(_ panel: ClipboardPanel, didPick text: String) {
        session.insertText(text)
        dismissPanels()
    }
}

// MARK: - Text editing panel

extension KeyboardViewController: EditPanelDelegate {
    private func showEditPanel() {
        dismissPanels()
        let panel = EditPanel(theme: keyboardView.theme)
        panel.delegate = self
        presentPanel(panel)
        editPanel = panel
    }

    func editPanelClose(_ panel: EditPanel) {
        dismissPanels()
    }

    func editPanel(_ panel: EditPanel, perform action: EditAction) {
        switch action {
        case .left: session.jump(.left)
        case .right: session.jump(.right)
        case .wordLeft: session.jump(.wordLeft)
        case .wordRight: session.jump(.wordRight)
        case .lineStart: session.jump(.lineStart)
        case .lineEnd: session.jump(.lineEnd)
        case .undo:
            if !session.undo() { panel.flash("Nothing to undo. Undo works on what you've typed since the cursor last moved.") }
        case .redo:
            if !session.redo() { panel.flash("Nothing to redo.") }
        case .copy, .cut:
            guard fullAccess else {
                panel.flash("Copy and paste need Full Access turned on.")
                return
            }
            guard let selected = proxy.selectedText, !selected.isEmpty else {
                panel.flash("Nothing selected. Double-tap a word in the app to select it.")
                return
            }
            UIPasteboard.general.string = selected
            if action == .cut {
                session.deleteSelection()
                panel.flash("Cut")
            } else {
                panel.flash("Copied")
            }
        case .paste:
            guard fullAccess else {
                panel.flash("Copy and paste need Full Access turned on.")
                return
            }
            guard let text = UIPasteboard.general.string, !text.isEmpty else {
                panel.flash("There's no text on the clipboard.")
                return
            }
            session.insertText(text)
        case .delete:
            (self as KeyboardViewDelegate).keyboardView(keyboardView, backspaceWholeWord: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.session.resync()
            self?.updateAutoShift()
        }
    }
}

// MARK: - Emoji panel

extension KeyboardViewController: EmojiPanelDelegate {
    private func showEmojiPanel() {
        dismissPanels()
        let panel = EmojiPanel(theme: keyboardView.theme)
        panel.delegate = self
        presentPanel(panel)
        emojiPanel = panel
    }

    private func insertEmoji(_ emoji: String) {
        session.insertText(emoji)
        feedback.keyDown(.character, hasFullAccess: fullAccess)
    }

    func emojiPanelClose(_ panel: EmojiPanel) {
        dismissPanels()
    }

    func emojiPanel(_ panel: EmojiPanel, didPick emoji: String) {
        insertEmoji(emoji)
    }

    func emojiPanelBackspace(_ panel: EmojiPanel) {
        (self as KeyboardViewDelegate).keyboardView(keyboardView, backspaceWholeWord: false)
        feedback.keyDown(.backspace, hasFullAccess: fullAccess)
    }

    func emojiPanelNextKeyboard(_ panel: EmojiPanel) {
        advanceToNextInputMode()
    }

    func emojiPanelBeginSearch(_ panel: EmojiPanel) {
        startEmojiSearch()
    }

    /// Search box at the top, a row of matching emoji under it, and the keys to type with.
    private func startEmojiSearch() {
        emojiPanel?.removeFromSuperview()
        emojiPanel = nil
        let stripHeight: CGFloat = 44
        barHeightConstraint?.constant = Metrics.barHeight + stripHeight
        updateHeight()

        let field = GifSearchField(isDark: isDark, placeholder: "Search emoji")
        field.onCancel = { [weak self] in self?.showEmojiPanel() }
        let strip = EmojiResultsStrip(theme: keyboardView.theme)
        strip.onPick = { [weak self] emoji in
            EmojiStore.shared.noteUsed(emoji)
            self?.insertEmoji(emoji)
        }
        for view in [field, strip] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(view)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: view.topAnchor),
            field.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            field.heightAnchor.constraint(equalToConstant: Metrics.barHeight),
            strip.topAnchor.constraint(equalTo: field.bottomAnchor),
            strip.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            strip.heightAnchor.constraint(equalToConstant: stripHeight),
        ])
        gifSearchField = field
        emojiStrip = strip
        searchIsEmoji = true
        gifQuery = ""
        updateEmojiResults("")
        if keyboardView.mode != .letters { keyboardView.mode = .letters }
        keyboardView.returnKeyType = .done
        keyboardView.isHidden = false
        suggestionBar.isHidden = true
        shiftState = .off
    }

    private func updateEmojiResults(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            let recents = EmojiStore.shared.recents
            emojiStrip?.setEmojis(recents, emptyMessage: recents.isEmpty ? "Type to search emoji" : nil)
        } else {
            emojiStrip?.setEmojis(EmojiStore.shared.search(trimmed), emptyMessage: "No emoji found")
        }
    }
}
